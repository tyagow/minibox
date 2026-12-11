import AppKit
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Swappable HUD View Modes (Rule R06)

public enum TickerHUDViewMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case strip
    case inboxStack = "inbox_stack"
    case board
    case focus
    case calmPill = "calm_pill"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .strip: return "Radar Strip"
        case .inboxStack: return "Inbox IA"
        case .board: return "Mapa IA"
        case .focus: return "Deck Focus"
        case .calmPill: return "Calm Pill"
        }
    }

    public var shortLabel: String {
        switch self {
        case .strip: return "Radar"
        case .inboxStack: return "Inbox"
        case .board: return "Mapa"
        case .focus: return "Focus"
        case .calmPill: return "Pill"
        }
    }

    public var symbolName: String {
        switch self {
        case .strip: return "rectangle.split.3x1"
        case .inboxStack: return "rectangle.stack.fill"
        case .board: return "point.3.connected.trianglepath.dotted"
        case .focus: return "scope"
        case .calmPill: return "bell.badge"
        }
    }

    /// Clear 1-line cognitive purpose explaining WHY this view exists.
    public var cognitiveRole: String {
        switch self {
        case .strip: return "Layer 0 · Radar periférico limpo"
        case .inboxStack: return "Layer 1 · Triagem IA sem ruído técnico"
        case .board: return "Layer 1.5 · Clusters por causa-raiz & entidade"
        case .focus: return "Layer 2 · 1 decisão por vez + contexto"
        case .calmPill: return "Layer 0 · Presença mínima silenciosa"
        }
    }

    /// Detailed rationale shown inside the HUD Director gallery.
    public var rationale: String {
        switch self {
        case .strip:
            return "Acompanha o fluxo com manchetes traduzidas em linguagem humana sem ocupar altura enquanto coda."
        case .inboxStack:
            return "IA limpa IDs técnicos e jargões, resume com Pulso IA e deixa você filtrar ou destacar canais em 1 clique."
        case .board:
            return "Agrupa automaticamente o dump em ilhas por causa-raiz (mesmo IP, PR, agente ou domínio) — sem colunas mortas."
        case .focus:
            return "Isola um card por vez com filtros e setas ←/→ para decidir com calma e abrir o Layer 2 dinâmico."
        case .calmPill:
            return "Para reuniões ou foco total: mostra só o contador discreto e expande em 1 clique."
        }
    }

    /// Spatial multi-island glass views (no opaque outer box, floating glass islands with shadows).
    public var isSpatialIslandSurface: Bool {
        switch self {
        case .inboxStack, .board, .focus: return true
        case .strip, .calmPill: return false
        }
    }

    public var next: TickerHUDViewMode {
        switch self {
        case .strip: return .inboxStack
        case .inboxStack: return .board
        case .board: return .focus
        case .focus: return .calmPill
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
public final class TickerHUDRuntimeState {
    public static let shared = TickerHUDRuntimeState()

    public var isInspectOpen = false
    public var isVoiceListening: Bool = false
    var activeUtilityPopover: TickerHUDUtilityKind? = nil

    public init() {}
}

enum TickerHUDUtilityKind: Equatable {
    case assistant
    case urgency
}

@MainActor
public final class TickerHUDController: NSObject, NSWindowDelegate {
    private let store: TickerStore
    private let config: TickerConfigStore
    private let modeStore: TickerHUDModeStore
    private let runtimeState: TickerHUDRuntimeState

    private var hudPanel: TickerHUDPanel?
    private var quickPostPanel: TickerQuickPostPanel?
    private var inspectPanel: TickerItemInspectPanel?
    private var inspectHostingView: NSHostingView<TickerItemInspectView>?
    private var inspectedItemID: UUID?
    private var inspectAnchorX: CGFloat?
    private var inspectOriginRect: NSRect?
    private var inspectWasManuallyMoved: Bool = false
    private var inspectGeneration: UInt64 = 0

    private var utilityPanel: TickerUtilityPopoverPanel?
    private var utilityKind: TickerHUDUtilityKind?
    private var utilityAnchorX: CGFloat?
    private var utilityOriginRect: NSRect?
    private var utilityGlobalClickMonitor: Any?
    private var utilityLocalClickMonitor: Any?

    private var widgetWindowController: TickerFloatingWidgetWindowController?
    private let deckStore: TickerWidgetDeckStore

    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var expiryTimer: Timer?
    private var hudMovePersistTask: Task<Void, Never>?

    private var lastAppliedWidthFraction: Double
    private var isApplyingLayout = false
    private var isResizingHUD = false
    private var dragStartFrame: NSRect?
    private var isInboxAutoHideCollapsed = false
    private var autoHideAnimGeneration: UInt64 = 0
    private var lastVisibleHUDMode: TickerHUDViewMode = .inboxStack
    private var allowStandaloneCalmPill: Bool = false

    private static let minFloatingWidth: CGFloat = 360
    private static let magneticSnapThreshold: CGFloat = 24
    private static let calmPillWidth: CGFloat = 456
    private static let calmPillHeight: CGFloat = 40
    private static let collapsedInboxHeight: CGFloat = 64

    public init(
        store: TickerStore,
        config: TickerConfigStore,
        modeStore: TickerHUDModeStore = .shared,
        deckStore: TickerWidgetDeckStore = .shared,
        runtimeState: TickerHUDRuntimeState = .shared
    ) {
        self.store = store
        self.config = config
        self.modeStore = modeStore
        self.deckStore = deckStore
        self.runtimeState = runtimeState
        self.lastAppliedWidthFraction = config.floatingWidthFraction
        if modeStore.viewMode != .calmPill {
            self.lastVisibleHUDMode = modeStore.viewMode
        }
        super.init()

        let widgetsCtrl = TickerFloatingWidgetWindowController(
            store: store,
            config: config,
            deckStore: deckStore,
            onSelectItem: { [weak self] item in
                self?.presentInspectPanel(for: item)
            },
            onOpenMissionControl: { [weak self] in
                self?.openMissionControl()
            }
        )
        self.widgetWindowController = widgetsCtrl
        deckStore.onDeckChanged = { [weak self] in
            self?.widgetWindowController?.syncWindows()
        }
    }

    public var isVisible: Bool {
        hudPanel?.isVisible ?? false
    }

    public var isDelegatedToLivingCapsule: Bool {
        isCalmPillDelegatedToLivingCapsule
    }

    public func toggleHUD() {
        if isVisible {
            hideHUD()
        } else {
            showHUD(userInitiated: true)
        }
    }

    public func selectViewMode(_ mode: TickerHUDViewMode, userInitiated: Bool = true) {
        if mode != .calmPill {
            lastVisibleHUDMode = mode
            allowStandaloneCalmPill = false
        } else if userInitiated {
            allowStandaloneCalmPill = true
        }
        let modeChanged = (modeStore.viewMode != mode)
        if modeChanged {
            modeStore.viewMode = mode
        }
        if userInitiated && !isVisible {
            showHUD(userInitiated: false)
        } else {
            refreshLayout()
        }
    }

    private var isCalmPillDelegatedToLivingCapsule: Bool {
        modeStore.viewMode == .calmPill
            && MiniBoxAppContextStore.shared.universalWidgetEnabled
            && !allowStandaloneCalmPill
    }

    public func showHUD(userInitiated: Bool = false) {
        if userInitiated && isCalmPillDelegatedToLivingCapsule {
            let promoted: TickerHUDViewMode = !store.pendingActionItems.isEmpty
                ? .inboxStack
                : (lastVisibleHUDMode == .calmPill ? .strip : lastVisibleHUDMode)
            modeStore.viewMode = promoted
            lastVisibleHUDMode = promoted
            allowStandaloneCalmPill = false
        } else if modeStore.viewMode != .calmPill {
            lastVisibleHUDMode = modeStore.viewMode
        }

        config.isHUDVisible = true
        store.pruneExpired()
        startExpiryTimer()

        if isCalmPillDelegatedToLivingCapsule {
            hudPanel?.orderOut(nil)
            widgetWindowController?.syncWindows()
            return
        }

        if let existing = hudPanel {
            applyWindowChrome(to: existing)
            applyLayout(to: existing, animate: true)
            existing.orderFrontRegardless()
            widgetWindowController?.syncWindows()
            return
        }

        guard NSApp != nil else { return }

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
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isMovableByWindowBackground = false
        panel.delegate = self
        panel.onSmartDragBegin = { [weak self, weak panel] in
            guard let self, let panel else { return }
            self.dragStartFrame = panel.frame
            self.hudMovePersistTask?.cancel()
            self.dismissInspectPanel()
        }
        panel.onSmartDragEnd = { [weak self] finalFrame in
            guard let self else { return }
            self.hudMovePersistTask?.cancel()
            self.hudMovePersistTask = nil
            self.handleInteractiveMoveEnded(finalFrame)
        }
        applyWindowChrome(to: panel)

        let rootView = TickerHUDMarqueeBarView(
            store: store,
            config: config,
            modeStore: modeStore,
            deckStore: deckStore,
            urgencyStore: TickerUrgencyStore.shared,
            synthesisStore: TickerAISynthesisStore.shared,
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
            onToggleAssistant: { [weak self] in self?.toggleUtilityPopover(.assistant) },
            onToggleUrgency: { [weak self] in self?.toggleUtilityPopover(.urgency) },
            onOpenMissionControl: { [weak self] in self?.openMissionControl() },
            onSelectViewMode: { [weak self] mode in
                self?.selectViewMode(mode, userInitiated: true)
            },
            onHide: { [weak self] in self?.hideHUD() },
            onRequestLayoutRefresh: { [weak self] in
                guard let self, !self.isApplyingLayout else { return }
                self.refreshLayout()
            },
            onBeginEdgeResize: { [weak self] in
                self?.hudMovePersistTask?.cancel()
                self?.dismissInspectPanel()
                self?.dismissUtilityPopover()
                self?.isResizingHUD = true
            },
            onEndEdgeResize: { [weak self] finalFrame in
                self?.handleEdgeResizeEnded(finalFrame)
            },
            onAutoHideCollapsedChanged: { [weak self] collapsed in
                self?.setInboxAutoHideCollapsed(collapsed)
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
        widgetWindowController?.syncWindows()
    }

    public func hideHUD() {
        config.isHUDVisible = false
        isInboxAutoHideCollapsed = false
        allowStandaloneCalmPill = false
        hudMovePersistTask?.cancel()
        hudMovePersistTask = nil
        stopExpiryTimer()
        dismissInspectPanel()
        dismissUtilityPopover()
        widgetWindowController?.closeAll()
        guard let panel = hudPanel else { return }
        panel.delegate = nil
        panel.orderOut(nil)
        panel.close()
        hudPanel = nil
    }

    public func refreshLayout() {
        widgetWindowController?.syncWindows()
        if modeStore.viewMode != .inboxStack || !config.autoHideOnIdle {
            isInboxAutoHideCollapsed = false
        }
        if isCalmPillDelegatedToLivingCapsule {
            hudPanel?.orderOut(nil)
            return
        }
        guard let panel = hudPanel else {
            if config.isHUDVisible {
                showHUD()
            }
            return
        }
        if config.isHUDVisible && !panel.isVisible {
            panel.orderFrontRegardless()
        }
        hudMovePersistTask?.cancel()
        isApplyingLayout = true
        defer { isApplyingLayout = false }

        applyWindowChrome(to: panel)

        // If the user adjusted the floatingWidthFraction slider in Design Studio,
        // apply the new width while preserving their custom floating anchor.
        let fractionChanged = abs(config.floatingWidthFraction - lastAppliedWidthFraction) > 0.001
        if fractionChanged {
            lastAppliedWidthFraction = config.floatingWidthFraction
            if modeStore.viewMode == .strip, config.position == .floating, config.hasCustomFrame {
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
        repositionUtilityPopoverIfNeeded()
    }

    private func applyWindowChrome(to panel: TickerHUDPanel) {
        let spec = TickerHUDViewSpec.spec(for: modeStore.viewMode, stripBarHeight: config.density.barHeight)
        panel.allowsKeyFocus = spec.isSpatialIslandSurface
        panel.allowsSmartPanelDrag = spec.allowsSmartPanelDrag
        panel.hasShadow = !spec.isSpatialIslandSurface
        panel.level = spec.isSpatialIslandSurface ? .floating : .statusBar
        panel.invalidateShadow()
    }

    private func setInboxAutoHideCollapsed(_ collapsed: Bool) {
        guard modeStore.viewMode == .inboxStack,
              let panel = hudPanel else {
            isInboxAutoHideCollapsed = false
            return
        }
        guard isInboxAutoHideCollapsed != collapsed else { return }
        isInboxAutoHideCollapsed = collapsed
        hudMovePersistTask?.cancel()
        hudMovePersistTask = nil

        let current = panel.frame
        let screen = screenFor(frame: current) ?? activeScreen() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let targetFrame: NSRect
        if collapsed {
            let pillH = Self.collapsedInboxHeight
            let clampedY = min(max(current.maxY - pillH, visible.minY + 8), visible.maxY - pillH - 8)
            targetFrame = NSRect(
                x: round(current.origin.x),
                y: round(clampedY),
                width: round(current.width),
                height: pillH
            )
        } else {
            let savedHeight = config.inboxFrame?.height ?? CGFloat(config.inboxStackHeight)
            let fullH = min(max(savedHeight, 260), min(820, visible.height - 24))
            let desiredY = current.maxY - fullH
            let clampedY = min(max(desiredY, visible.minY + 8), visible.maxY - fullH - 8)
            targetFrame = NSRect(
                x: round(current.origin.x),
                y: round(clampedY),
                width: round(current.width),
                height: round(fullH)
            )
        }

        autoHideAnimGeneration &+= 1
        let capturedGen = autoHideAnimGeneration
        isApplyingLayout = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(targetFrame, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.autoHideAnimGeneration == capturedGen else { return }
                self.isApplyingLayout = false
            }
        })
    }

    public func resetFloatingPosition() {
        dismissInspectPanel()
        config.clearCustomFrame()
        config.clearInboxFrame()
        config.clearBoardFrame()
        config.clearFocusFrame()
        config.clearPillOrigin()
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
            styleMask: [.borderless, .nonactivatingPanel],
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

    // MARK: - HUD Utility Popovers (Assistente de HUD ✨ & Urgência/Sons 🔔)

    private func toggleUtilityPopover(_ kind: TickerHUDUtilityKind) {
        if utilityKind == kind, utilityPanel?.isVisible == true {
            dismissUtilityPopover()
            return
        }
        presentUtilityPopover(kind)
    }

    private func presentUtilityPopover(_ kind: TickerHUDUtilityKind) {
        dismissInspectPanel()
        dismissUtilityPopover()

        let mousePoint = NSEvent.mouseLocation
        utilityKind = kind
        utilityAnchorX = mousePoint.x
        utilityOriginRect = originatingFrame(at: mousePoint)
        runtimeState.activeUtilityPopover = kind

        let initialTab: TickerHUDDirectorTab = (kind == .urgency) ? .urgency : .views

        let rootView = TickerHUDUtilityPopoverContainer(
            initialTab: initialTab,
            store: store,
            config: config,
            modeStore: modeStore,
            urgencyStore: TickerUrgencyStore.shared,
            undoStore: TickerHUDAssistantUndoStore.shared,
            onSelectViewMode: { [weak self] mode in
                self?.selectViewMode(mode, userInitiated: true)
            },
            onLayoutApplied: { [weak self] in
                self?.refreshLayout()
            },
            onClose: { [weak self] in
                self?.dismissUtilityPopover()
            }
        )

        let screen = screenFor(frame: hudPanel?.frame ?? utilityOriginRect ?? .zero)
            ?? activeScreen()
            ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width: CGFloat = min(740, max(580, visible.width - 80))
        let height: CGFloat = min(580, max(460, visible.height - 96))

        // Smart placement: try placing comfortably beside the Ticker HUD if room exists, else center cleanly
        let origin: NSPoint = {
            if let hudRect = hudPanel?.frame, hudPanel?.isVisible == true {
                let leftCandidateX = hudRect.minX - width - 16
                let rightCandidateX = hudRect.maxX + 16
                let alignedY = min(max(hudRect.maxY - height, visible.minY + 24), visible.maxY - height - 24)
                if leftCandidateX >= visible.minX + 16 {
                    return NSPoint(x: round(leftCandidateX), y: round(alignedY))
                }
                if rightCandidateX + width <= visible.maxX - 16 {
                    return NSPoint(x: round(rightCandidateX), y: round(alignedY))
                }
            }
            return NSPoint(
                x: round(visible.midX - width / 2),
                y: round(visible.midY - height / 2)
            )
        }()

        let targetFrame = NSRect(origin: origin, size: NSSize(width: width, height: height))
        let panel = TickerUtilityPopoverPanel(
            contentRect: targetFrame,
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Configurar Ticker HUD"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        let toolbar = NSToolbar(identifier: NSToolbar.Identifier("TickerDirectorUnifiedToolbar"))
        toolbar.showsBaselineSeparator = false
        panel.toolbar = toolbar
        panel.toolbarStyle = .unifiedCompact
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = false
        panel.minSize = NSSize(width: 580, height: 440)
        panel.maxSize = NSSize(width: 1120, height: 860)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.dismissUtilityPopover() }

        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.alphaValue = 0

        // Non-activating key panel: freely movable, freely resizable, stays open while you test Ticker live!
        panel.makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }

        self.utilityPanel = panel
    }

    private func dismissUtilityPopover() {
        removeUtilityOutsideClickMonitors()
        if let panel = utilityPanel {
            panel.delegate = nil
            panel.orderOut(nil)
            panel.close()
        }
        utilityPanel = nil
        utilityKind = nil
        utilityAnchorX = nil
        utilityOriginRect = nil
        runtimeState.activeUtilityPopover = nil
        runtimeState.isVoiceListening = false
    }

    private func repositionUtilityPopoverIfNeeded() {
        // Director window is freely movable & resizable by the user — never yank it back on layout changes.
    }

    private func installUtilityOutsideClickMonitors() {
        removeUtilityOutsideClickMonitors()

        utilityGlobalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.utilityPanel, panel.isVisible else { return }
                guard !self.runtimeState.isVoiceListening else { return }
                let point = NSEvent.mouseLocation
                if !panel.frame.contains(point) {
                    self.dismissUtilityPopover()
                }
            }
        }

        utilityLocalClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let panel = self.utilityPanel, panel.isVisible else { return }
                guard !self.runtimeState.isVoiceListening else { return }
                if event.window === panel { return }
                // Allow Picker / Menu popups opened from inside the utility panel to stay open
                if let win = event.window, (win.level.rawValue > panel.level.rawValue || win.parent === panel) {
                    return
                }
                let point = NSEvent.mouseLocation
                if !panel.frame.contains(point) {
                    if let hud = self.hudPanel, hud.frame.contains(point) {
                        return
                    }
                    self.dismissUtilityPopover()
                }
            }
            return event
        }
    }

    private func removeUtilityOutsideClickMonitors() {
        if let utilityGlobalClickMonitor {
            NSEvent.removeMonitor(utilityGlobalClickMonitor)
            self.utilityGlobalClickMonitor = nil
        }
        if let utilityLocalClickMonitor {
            NSEvent.removeMonitor(utilityLocalClickMonitor)
            self.utilityLocalClickMonitor = nil
        }
    }

    // MARK: - Item Inspect Popover (Spacious, Resizable, Keyboard-Focusable)

    private func defaultInspectWidth(for item: TickerItem) -> CGFloat {
        if config.hasCustomDetailSize {
            return min(max(CGFloat(config.detailWidth), 440), 960)
        }
        if item.interaction != nil {
            return 640
        }
        return TickerItemInspectView.defaultCardWidth
    }

    private func minimumInspectHeight(for item: TickerItem) -> CGFloat {
        if item.interaction != nil {
            return 520
        }
        let hasDetails = !(item.details?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasVisual = item.visual?.hasCompactPreviewContent == true
        return (hasDetails || hasVisual) ? 460 : 360
    }

    private func presentInspectPanel(for item: TickerItem) {
        // Clicking the already-inspected headline toggles it closed cleanly.
        if inspectedItemID == item.id, inspectPanel?.isVisible == true {
            dismissInspectPanel()
            return
        }

        dismissUtilityPopover()
        dismissInspectPanel()

        let mousePoint = NSEvent.mouseLocation
        inspectGeneration &+= 1
        let capturedGeneration = inspectGeneration
        inspectedItemID = item.id
        inspectAnchorX = mousePoint.x
        inspectOriginRect = originatingFrame(at: mousePoint)
        inspectWasManuallyMoved = false

        let cardWidth = defaultInspectWidth(for: item)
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
            onOpenMissionControl: { [weak self] in
                self?.dismissInspectPanel()
                self?.openMissionControl()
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
        hosting.frame = NSRect(x: 0, y: 0, width: cardWidth, height: 560)
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        hosting.sizingOptions = []
        let naturalHeight = fitting.height.isFinite ? ceil(fitting.height) : 460
        let maxHeight = maxInspectCardHeight(originRect: inspectOriginRect)
        let minComfortable = min(minimumInspectHeight(for: item), maxHeight)
        let preferredHeight: CGFloat
        if config.hasCustomDetailSize {
            preferredHeight = min(max(CGFloat(config.detailHeight), minComfortable, naturalHeight), maxHeight)
        } else {
            preferredHeight = min(max(naturalHeight, minComfortable), maxHeight)
        }
        let targetFrame = computeInspectFrame(
            width: cardWidth,
            height: preferredHeight,
            anchorX: inspectAnchorX,
            originRect: inspectOriginRect
        )

        let panel = TickerItemInspectPanel(
            contentRect: targetFrame,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.minSize = NSSize(width: 440, height: 380)
        panel.maxSize = NSSize(width: 960, height: 860)
        panel.delegate = self
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onEscape = { [weak self] in self?.dismissInspectPanel() }
        panel.contentView = hosting
        panel.alphaValue = 0

        // Non-activating key panel: accepts full keyboard input right on the active Space without switching Desktops.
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

    public func windowWillMove(_ notification: Notification) {
        guard let win = notification.object as? NSWindow,
              win === hudPanel,
              !isApplyingLayout,
              !isResizingHUD else { return }
        if dragStartFrame == nil {
            dragStartFrame = win.frame
        }
        dismissInspectPanel()
    }

    public func windowWillClose(_ notification: Notification) {
        guard let win = notification.object as? NSWindow else { return }
        if win === utilityPanel {
            utilityPanel?.delegate = nil
            utilityPanel = nil
            utilityKind = nil
            utilityAnchorX = nil
            utilityOriginRect = nil
            runtimeState.activeUtilityPopover = nil
            runtimeState.isVoiceListening = false
        }
    }

    public func windowDidMove(_ notification: Notification) {
        guard let win = notification.object as? NSWindow else { return }
        if win === inspectPanel {
            inspectWasManuallyMoved = true
            return
        }
        guard win === hudPanel,
              !isApplyingLayout,
              !isResizingHUD else { return }
        hudMovePersistTask?.cancel()
        hudMovePersistTask = Task { @MainActor [weak self, weak win] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, let self, let win, win === self.hudPanel else { return }
            guard (NSEvent.pressedMouseButtons & 1) == 0 else { return }
            self.hudMovePersistTask = nil
            self.handleInteractiveMoveEnded(win.frame)
        }
    }

    public func windowDidEndLiveResize(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win === inspectPanel else { return }
        config.saveDetailSize(win.frame.size)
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
            let maxHeight = self.maxInspectCardHeight(originRect: self.inspectOriginRect)
            let currentItem = self.inspectedItemID.flatMap { id in
                self.store.items.first(where: { $0.id == id })
            }
            let minFloor = min(currentItem.map { self.minimumInspectHeight(for: $0) } ?? 380, maxHeight)
            // ScrollView inside NSHostingView under-reports fittingSize; only grow cleanly, never collapse.
            let cappedHeight = min(max(naturalHeight, minFloor), maxHeight)
            let targetHeight = min(max(panel.frame.height, cappedHeight), maxHeight)
            guard abs(targetHeight - panel.frame.height) > 2 else { return }
            let updated: NSRect
            if self.inspectWasManuallyMoved {
                // Keep the user's chosen monitor & x-position intact; grow height cleanly in place.
                let screen = panel.screen ?? self.screenFor(frame: panel.frame) ?? NSScreen.main
                let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
                let clampedHeight = min(targetHeight, visible.height - 24)
                let nextY = min(max(panel.frame.maxY - clampedHeight, visible.minY + 12), visible.maxY - clampedHeight - 12)
                updated = NSRect(x: panel.frame.origin.x, y: round(nextY), width: panel.frame.width, height: round(clampedHeight))
            } else {
                updated = self.computeInspectFrame(
                    width: panel.frame.width,
                    height: targetHeight,
                    anchorX: self.inspectAnchorX,
                    originRect: self.inspectOriginRect
                )
            }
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
        inspectOriginRect = nil
        inspectWasManuallyMoved = false
        runtimeState.isInspectOpen = false
    }

    private func repositionInspectPanelIfNeeded() {
        guard let inspect = inspectPanel, inspect.isVisible else { return }
        let updated = computeInspectFrame(
            width: inspect.frame.width,
            height: inspect.frame.height,
            anchorX: inspectAnchorX,
            originRect: hudPanel?.frame ?? inspectOriginRect
        )
        inspect.setFrame(updated, display: true, animate: true)
    }

    private func originatingFrame(at point: NSPoint) -> NSRect? {
        if let widgetFrame = widgetWindowController?.panelFrame(containing: point) {
            return widgetFrame
        }
        if let hud = hudPanel, hud.isVisible, hud.frame.contains(point) {
            return hud.frame
        }
        if let appWindows = NSApp?.windows {
            for win in appWindows where win.isVisible && win !== inspectPanel && win !== utilityPanel && win.frame.contains(point) {
                return win.frame
            }
        }
        return hudPanel?.frame
    }

    /// Tallest the inspect card may be: anchored to the originating panel or screen so tall Inbox
    /// stacks and floating widgets never squeeze the Inspect card into a narrow sliver.
    private func maxInspectCardHeight(originRect: NSRect? = nil) -> CGFloat {
        let anchorRect = originRect ?? hudPanel?.frame ?? computeTargetFrame(for: config.position)
        let screen = screenFor(frame: anchorRect) ?? activeScreen() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        if anchorRect.height > 120 {
            return max(380, min(visible.height - 48, 760))
        }

        let spaceAbove = visible.maxY - anchorRect.maxY
        let spaceBelow = anchorRect.minY - visible.minY
        let usable = (config.position == .bottom) ? spaceAbove : max(spaceAbove, spaceBelow)

        let edgeAllowance: CGFloat = 8 + 20  // HUD spacing + screen-edge margin
        let bounded = min(usable - edgeAllowance, visible.height - 24, 760)
        return max(360, bounded)
    }

    private func computeInspectFrame(
        width: CGFloat,
        height: CGFloat,
        anchorX: CGFloat?,
        originRect: NSRect? = nil
    ) -> NSRect {
        let anchorRect = originRect ?? hudPanel?.frame ?? computeTargetFrame(for: config.position)
        let screen = screenFor(frame: anchorRect) ?? activeScreen() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let spacing: CGFloat = 12

        // For tall surfaces (Spatial Inbox or Floating Widgets), anchor cleanly side-by-side:
        // left of Inbox when Inbox sits on the right half of screen, right of Inbox when on the left half.
        if anchorRect.height > 120 {
            let spaceLeft = anchorRect.minX - visible.minX
            let spaceRight = visible.maxX - anchorRect.maxX
            let preferLeft = anchorRect.midX >= visible.midX
            let desiredX: CGFloat
            if preferLeft {
                if spaceLeft >= width + spacing + 12 {
                    desiredX = anchorRect.minX - width - spacing
                } else if spaceRight >= width + spacing + 12 {
                    desiredX = anchorRect.maxX + spacing
                } else {
                    desiredX = spaceLeft >= spaceRight
                        ? (anchorRect.minX - width - spacing)
                        : (anchorRect.maxX + spacing)
                }
            } else {
                if spaceRight >= width + spacing + 12 {
                    desiredX = anchorRect.maxX + spacing
                } else if spaceLeft >= width + spacing + 12 {
                    desiredX = anchorRect.minX - width - spacing
                } else {
                    desiredX = spaceRight >= spaceLeft
                        ? (anchorRect.maxX + spacing)
                        : (anchorRect.minX - width - spacing)
                }
            }
            let clampedX = min(max(desiredX, visible.minX + 12), visible.maxX - width - 12)
            let desiredY = anchorRect.maxY - height
            let clampedY = min(max(desiredY, visible.minY + 12), visible.maxY - height - 12)
            return NSRect(x: round(clampedX), y: round(clampedY), width: width, height: height)
        }

        let desiredX = (anchorX ?? anchorRect.midX) - width / 2
        let clampedX = min(max(desiredX, visible.minX + 12), visible.maxX - width - 12)

        let stripSpacing: CGFloat = 8
        let spaceBelow = anchorRect.minY - visible.minY
        let showAbove = (config.position == .bottom) || (spaceBelow < height + stripSpacing + 12)

        let desiredY: CGFloat
        if showAbove {
            desiredY = anchorRect.maxY + stripSpacing
        } else {
            desiredY = anchorRect.minY - height - stripSpacing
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
                // Allow native popovers ("Salvar Template") & Menus ("Send To…") opened from Inspect to stay open
                if let win = event.window {
                    guard win.level.rawValue <= inspect.level.rawValue else { return }
                    if win.parent === inspect { return }
                }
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
        let capturedStartFrame = dragStartFrame
        dragStartFrame = nil
        guard let panel = hudPanel else { return }
        let screen = screenFor(frame: droppedFrame) ?? activeScreen() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let spec = TickerHUDViewSpec.spec(for: modeStore.viewMode, stripBarHeight: config.density.barHeight)

        isApplyingLayout = true
        defer { isApplyingLayout = false }

        // Spatial views & Calm Pill persist their own independent frames —
        // NEVER overwrite Strip's customFrame or docking position!
        if modeStore.viewMode == .inboxStack {
            let clampedWidth = min(max(droppedFrame.width, spec.minSize.width), min(spec.maxSize.width, visible.width - 16))
            if isInboxAutoHideCollapsed {
                let pillH = Self.collapsedInboxHeight
                let clampedX = min(max(droppedFrame.origin.x, visible.minX + 8), visible.maxX - clampedWidth - 8)
                let clampedPillY = min(max(droppedFrame.origin.y, visible.minY + 8), visible.maxY - pillH - 8)
                let clampedPillFrame = NSRect(
                    x: round(clampedX),
                    y: round(clampedPillY),
                    width: round(clampedWidth),
                    height: pillH
                )
                let savedFullHeight = min(
                    max(config.inboxFrame?.height ?? CGFloat(config.inboxStackHeight), spec.minSize.height),
                    min(spec.maxSize.height, visible.height - 16)
                )
                let expandedY = min(
                    max(clampedPillFrame.maxY - savedFullHeight, visible.minY + 8),
                    visible.maxY - savedFullHeight - 8
                )
                config.saveInboxFrame(
                    NSRect(
                        x: clampedPillFrame.origin.x,
                        y: round(expandedY),
                        width: clampedPillFrame.width,
                        height: round(savedFullHeight)
                    )
                )
                if clampedPillFrame != droppedFrame {
                    panel.setFrame(clampedPillFrame, display: true, animate: true)
                }
                return
            }
            let clampedFrame = TickerSurfaceGeometry.clampFrame(droppedFrame, spec: spec, in: visible)
            config.saveInboxFrame(clampedFrame)
            if clampedFrame != droppedFrame {
                panel.setFrame(clampedFrame, display: true, animate: true)
            }
            return
        }

        if modeStore.viewMode == .board {
            let clampedFrame = TickerSurfaceGeometry.clampFrame(droppedFrame, spec: spec, in: visible)
            config.saveBoardFrame(clampedFrame)
            if clampedFrame != droppedFrame {
                panel.setFrame(clampedFrame, display: true, animate: true)
            }
            return
        }

        if modeStore.viewMode == .focus {
            let clampedFrame = TickerSurfaceGeometry.clampFrame(droppedFrame, spec: spec, in: visible)
            config.saveFocusFrame(clampedFrame)
            if clampedFrame != droppedFrame {
                panel.setFrame(clampedFrame, display: true, animate: true)
            }
            return
        }

        if modeStore.viewMode == .calmPill {
            let clampedFrame = TickerSurfaceGeometry.clampFrame(droppedFrame, spec: spec, in: visible)
            config.savePillOrigin(clampedFrame.origin)
            if clampedFrame != droppedFrame {
                panel.setFrame(clampedFrame, display: true, animate: true)
            }
            return
        }

        // For Strip mode: any deliberate drag horizontally (>=18pt) or vertically (>=14pt) immediately
        // detaches into Free Float and persists the exact dropped position across any monitor!
        if TickerSurfaceGeometry.shouldStripRemainDocked(
            position: config.position,
            startFrame: capturedStartFrame,
            droppedFrame: droppedFrame,
            in: visible
        ) {
            config.clearCustomFrame()
            applyLayout(to: panel, on: screen, animate: true)
            return
        }

        let clampedFrame = TickerSurfaceGeometry.clampFrame(droppedFrame, spec: spec, in: visible)
        config.position = .floating
        config.saveCustomFrame(clampedFrame)
        let fraction = min(max(Double(clampedFrame.width / max(visible.width, 1)), 0.35), 0.98)
        lastAppliedWidthFraction = fraction
        config.floatingWidthFraction = fraction

        if clampedFrame != droppedFrame {
            panel.setFrame(clampedFrame, display: true, animate: true)
        }
    }

    private func handleEdgeResizeEnded(_ finalFrame: NSRect) {
        isResizingHUD = false
        if modeStore.viewMode == .inboxStack {
            isApplyingLayout = true
            defer { isApplyingLayout = false }
            config.saveInboxFrame(finalFrame)
            return
        }
        if modeStore.viewMode == .board {
            isApplyingLayout = true
            defer { isApplyingLayout = false }
            config.saveBoardFrame(finalFrame)
            return
        }
        if modeStore.viewMode == .focus {
            isApplyingLayout = true
            defer { isApplyingLayout = false }
            config.saveFocusFrame(finalFrame)
            return
        }
        // Strip mode: resizing from either edge ALWAYS works, cleanly detaching docked Strip into Free Float!
        let screen = screenFor(frame: finalFrame) ?? activeScreen() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        isApplyingLayout = true
        defer { isApplyingLayout = false }

        config.position = .floating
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
            let stackWidth = min(max(CGFloat(config.inboxStackWidth), 360), 760)
            let stackHeight = min(max(CGFloat(config.inboxStackHeight), 260), 820)
            return NSSize(width: stackWidth, height: stackHeight)
        case .board:
            return NSSize(width: 900, height: 540)
        case .focus:
            return NSSize(width: 486, height: 372)
        }
    }

    private func computeTargetFrame(for position: TickerPosition, on preferredScreen: NSScreen? = nil) -> NSRect {
        if modeStore.viewMode == .inboxStack {
            let screen: NSScreen?
            if let preferredScreen {
                screen = preferredScreen
            } else if let saved = config.inboxFrame {
                let center = NSPoint(x: saved.midX, y: saved.midY)
                screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
                    ?? activeScreen()
                    ?? NSScreen.main
            } else if let hudPanel {
                screen = screenFor(frame: hudPanel.frame) ?? activeScreen() ?? NSScreen.main
            } else {
                screen = activeScreen() ?? NSScreen.main
            }
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let desiredSize = config.inboxFrame?.size ?? computeCompactModeSize(for: .inboxStack)
            let width = min(max(desiredSize.width, 360), min(760, visible.width - 24))
            let height = min(max(desiredSize.height, 260), min(820, visible.height - 24))
            let fullRect: NSRect
            if let saved = config.inboxFrame {
                let x = min(max(saved.origin.x, visible.minX + 8), visible.maxX - width - 8)
                let y = min(max(saved.origin.y, visible.minY + 8), visible.maxY - height - 8)
                fullRect = NSRect(x: round(x), y: round(y), width: round(width), height: round(height))
            } else {
                let edgeMargin: CGFloat = 14
                let defaultY: CGFloat = (position == .bottom)
                    ? visible.minY + 10
                    : visible.maxY - height - 18
                fullRect = NSRect(
                    x: round(visible.maxX - width - edgeMargin),
                    y: round(defaultY),
                    width: round(width),
                    height: round(height)
                )
            }
            if isInboxAutoHideCollapsed {
                let pillH = Self.collapsedInboxHeight
                let clampedPillY = min(max(fullRect.maxY - pillH, visible.minY + 8), visible.maxY - pillH - 8)
                return NSRect(x: fullRect.origin.x, y: round(clampedPillY), width: fullRect.width, height: pillH)
            }
            return fullRect
        }

        if modeStore.viewMode == .board {
            let spec = TickerHUDViewSpec.spec(for: .board)
            let screen: NSScreen?
            if let preferredScreen {
                screen = preferredScreen
            } else if let saved = config.boardFrame {
                let center = NSPoint(x: saved.midX, y: saved.midY)
                screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
                    ?? activeScreen()
                    ?? NSScreen.main
            } else if let hudPanel {
                screen = screenFor(frame: hudPanel.frame) ?? activeScreen() ?? NSScreen.main
            } else {
                screen = activeScreen() ?? NSScreen.main
            }
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let desiredSize = config.boardFrame?.size ?? spec.defaultSize
            let candidate: NSRect
            if let saved = config.boardFrame {
                candidate = saved
            } else {
                candidate = NSRect(
                    x: round(visible.midX - desiredSize.width / 2),
                    y: round(visible.maxY - desiredSize.height - 28),
                    width: desiredSize.width,
                    height: desiredSize.height
                )
            }
            return TickerSurfaceGeometry.clampFrame(candidate, spec: spec, in: visible)
        }

        if modeStore.viewMode == .focus {
            let spec = TickerHUDViewSpec.spec(for: .focus)
            let screen: NSScreen?
            if let preferredScreen {
                screen = preferredScreen
            } else if let saved = config.focusFrame {
                let center = NSPoint(x: saved.midX, y: saved.midY)
                screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
                    ?? activeScreen()
                    ?? NSScreen.main
            } else if let hudPanel {
                screen = screenFor(frame: hudPanel.frame) ?? activeScreen() ?? NSScreen.main
            } else {
                screen = activeScreen() ?? NSScreen.main
            }
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let desiredSize = config.focusFrame?.size ?? spec.defaultSize
            let candidate: NSRect
            if let saved = config.focusFrame {
                candidate = saved
            } else {
                candidate = NSRect(
                    x: round(visible.maxX - desiredSize.width - 22),
                    y: round(visible.maxY - desiredSize.height - 28),
                    width: desiredSize.width,
                    height: desiredSize.height
                )
            }
            return TickerSurfaceGeometry.clampFrame(candidate, spec: spec, in: visible)
        }

        if modeStore.viewMode == .calmPill {
            let size = computeCompactModeSize(for: .calmPill)
            let screen: NSScreen?
            if let preferredScreen {
                screen = preferredScreen
            } else if let savedOrigin = config.pillOrigin {
                let center = NSPoint(x: savedOrigin.x + size.width / 2, y: savedOrigin.y + size.height / 2)
                screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
                    ?? activeScreen()
                    ?? NSScreen.main
            } else if let hudPanel {
                screen = screenFor(frame: hudPanel.frame) ?? activeScreen() ?? NSScreen.main
            } else {
                screen = activeScreen() ?? NSScreen.main
            }
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let width = min(size.width, visible.width - 24)
            let height = min(size.height, visible.height - 24)
            if let savedOrigin = config.pillOrigin {
                let x = min(max(savedOrigin.x, visible.minX + 8), visible.maxX - width - 8)
                let y = min(max(savedOrigin.y, visible.minY + 8), visible.maxY - height - 8)
                return NSRect(x: round(x), y: round(y), width: round(width), height: round(height))
            }
            let edgeMargin: CGFloat = 14
            let defaultY: CGFloat = (position == .bottom)
                ? visible.minY + 10
                : visible.maxY - height - 14
            return NSRect(
                x: round(visible.maxX - width - edgeMargin),
                y: round(defaultY),
                width: round(width),
                height: round(height)
            )
        }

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
    var allowsKeyFocus: Bool = false
    var allowsSmartPanelDrag: Bool = false
    var onSmartDragBegin: (() -> Void)?
    var onSmartDragEnd: ((NSRect) -> Void)?

    private var pendingDownEvent: NSEvent?
    private var smartDragStartMouse: NSPoint = .zero
    private var smartDragStartOrigin: NSPoint = .zero
    private var isSmartDragging: Bool = false
    private var pushedDragCursor: Bool = false

    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        guard allowsSmartPanelDrag else {
            cancelSmartDragIfNeeded()
            super.sendEvent(event)
            return
        }

        switch event.type {
        case .leftMouseDown:
            cancelSmartDragIfNeeded()
            // Let explicit resize handles, direct drag handles, and text controls own their own events.
            if let hit = contentView?.hitTest(event.locationInWindow),
               isExcludedFromSmartDrag(hit) {
                super.sendEvent(event)
                return
            }
            pendingDownEvent = event
            smartDragStartMouse = NSEvent.mouseLocation
            smartDragStartOrigin = frame.origin
            isSmartDragging = false
            return

        case .leftMouseDragged:
            guard pendingDownEvent != nil else {
                super.sendEvent(event)
                return
            }
            let current = NSEvent.mouseLocation
            let dx = current.x - smartDragStartMouse.x
            let dy = current.y - smartDragStartMouse.y
            if !isSmartDragging {
                guard hypot(dx, dy) >= 5.0 else { return }
                isSmartDragging = true
                if !pushedDragCursor {
                    NSCursor.closedHand.push()
                    pushedDragCursor = true
                }
                onSmartDragBegin?()
            }
            setFrameOrigin(NSPoint(x: round(smartDragStartOrigin.x + dx), y: round(smartDragStartOrigin.y + dy)))
            return

        case .leftMouseUp:
            guard let down = pendingDownEvent else {
                super.sendEvent(event)
                return
            }
            let wasDragging = isSmartDragging
            cancelSmartDragIfNeeded()
            if wasDragging {
                onSmartDragEnd?(frame)
            } else {
                // Short click (< 5pt): replay mouseDown + mouseUp cleanly to SwiftUI buttons/chips!
                super.sendEvent(down)
                super.sendEvent(event)
            }
            return

        default:
            super.sendEvent(event)
        }
    }

    private func isExcludedFromSmartDrag(_ view: NSView) -> Bool {
        var cursor: NSView? = view
        while let current = cursor {
            if current is TickerSurfaceResizeNSView
                || current is TickerHeaderDragNSView
                || current is NSTextView
                || current is NSTextField {
                return true
            }
            cursor = current.superview
        }
        return false
    }

    private func cancelSmartDragIfNeeded() {
        if pushedDragCursor {
            NSCursor.pop()
            pushedDragCursor = false
        }
        pendingDownEvent = nil
        isSmartDragging = false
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

private final class TickerUtilityPopoverPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

private struct TickerHUDUtilityPopoverContainer: View {
    let initialTab: TickerHUDDirectorTab
    @Bindable var store: TickerStore
    @Bindable var config: TickerConfigStore
    @Bindable var modeStore: TickerHUDModeStore
    @Bindable var urgencyStore: TickerUrgencyStore
    @Bindable var undoStore: TickerHUDAssistantUndoStore
    let onSelectViewMode: (TickerHUDViewMode) -> Void
    let onLayoutApplied: () -> Void
    let onClose: () -> Void

    var body: some View {
        TickerHUDAssistantPopover(
            store: store,
            config: config,
            modeStore: modeStore,
            urgencyStore: urgencyStore,
            undoStore: undoStore,
            initialTab: initialTab,
            embeddedInWindow: true,
            onSelectViewMode: onSelectViewMode,
            onLayoutApplied: onLayoutApplied,
            onClose: onClose
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                VisualEffectBackdrop(
                    material: .hudWindow,
                    blendingMode: .behindWindow,
                    appearance: NSAppearance(named: .darkAqua)
                )
                Color(red: 0.048, green: 0.052, blue: 0.072).opacity(0.86)
                LinearGradient(
                    colors: [
                        .white.opacity(0.045),
                        .clear,
                        config.accentSwatch.color.opacity(0.03)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .ignoresSafeArea()
        )
        .ignoresSafeArea(.container, edges: .top)
        .preferredColorScheme(.dark)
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

    /// AAA high-contrast reading backdrop — COMPLETELY decoupled from low strip `config.opacity`
    /// so Detail Cards, Inbox Stack, Assistant, Urgency & Floating Widgets are ALWAYS crisp and legible!
    var cardBackdropTint: Color {
        switch theme {
        case .obsidianGlass:
            return Color(red: 0.08, green: 0.09, blue: 0.115).opacity(0.96)
        case .frostedLight:
            return Color(red: 0.975, green: 0.98, blue: 0.99).opacity(0.96)
        case .adaptiveSystem:
            let base = (colorScheme == .dark)
                ? Color(red: 0.09, green: 0.10, blue: 0.125)
                : Color(red: 0.975, green: 0.98, blue: 0.99)
            return base.opacity(0.96)
        case .notchRibbon:
            return Color(red: 0.06, green: 0.065, blue: 0.08).opacity(0.97)
        case .amberTerminal:
            return Color(red: 0.10, green: 0.085, blue: 0.07).opacity(0.96)
        }
    }

    var primaryText: Color {
        switch theme {
        case .obsidianGlass: return Color(white: 0.97)
        case .frostedLight: return Color(white: 0.09)
        case .adaptiveSystem: return colorScheme == .dark ? Color(white: 0.97) : Color(white: 0.09)
        case .notchRibbon: return Color(white: 0.96)
        case .amberTerminal: return Color(red: 0.97, green: 0.89, blue: 0.74)
        }
    }

    var secondaryText: Color {
        switch theme {
        case .obsidianGlass: return Color(white: 0.74)
        case .frostedLight: return Color(white: 0.30)
        case .adaptiveSystem: return colorScheme == .dark ? Color(white: 0.74) : Color(white: 0.30)
        case .notchRibbon: return Color(white: 0.72)
        case .amberTerminal: return Color(red: 0.84, green: 0.74, blue: 0.58)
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

// MARK: - Prism Orbit Spatial Glass Island Modifier

internal struct TickerGlassIsland: ViewModifier {
    var cornerRadius: CGFloat = 15
    var isCapsule: Bool = false
    let isLight: Bool
    let accent: Color
    let nsAppearance: NSAppearance?
    var customOpacity: Double? = nil
    var borderGlow: Color? = nil
    var isElevated: Bool = false
    var includeShadow: Bool = true

    func body(content: Content) -> some View {
        let tintOpacity = customOpacity ?? (isLight ? 0.86 : 0.72)
        let obsidianTint = isLight
            ? Color(red: 0.965, green: 0.97, blue: 0.985).opacity(tintOpacity)
            : Color(red: 0.05, green: 0.055, blue: 0.075).opacity(tintOpacity)
        let diagonalHighlight = LinearGradient(
            colors: [
                Color.white.opacity(isLight ? 0.32 : 0.07),
                Color.white.opacity(0.01),
                accent.opacity(0.05)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        let rimStroke = LinearGradient(
            colors: isLight
                ? [Color.white.opacity(0.75), Color.black.opacity(0.11), Color.black.opacity(0.06)]
                : [Color.white.opacity(0.30), Color.white.opacity(0.08), Color.white.opacity(0.04)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        let topSpecular = LinearGradient(
            colors: [
                Color.white.opacity(0),
                Color.white.opacity(isLight ? 0.55 : 0.16),
                Color.white.opacity(0)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )

        if isCapsule {
            content
                .background(
                    ZStack {
                        VisualEffectBackdrop(
                            material: isLight ? .menu : .hudWindow,
                            blendingMode: .behindWindow,
                            appearance: nsAppearance
                        )
                        obsidianTint
                        diagonalHighlight
                    }
                    .clipShape(Capsule())
                )
                .clipShape(Capsule())
                .overlay {
                    if let borderGlow {
                        Capsule()
                            .strokeBorder(borderGlow, lineWidth: 1.0)
                            .allowsHitTesting(false)
                    } else {
                        Capsule()
                            .strokeBorder(rimStroke, lineWidth: 0.8)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .top) {
                    topSpecular
                        .frame(height: 1)
                        .padding(.horizontal, 20)
                        .padding(.top, 0.5)
                        .allowsHitTesting(false)
                }
                .shadow(
                    color: includeShadow ? Color.black.opacity(isElevated ? 0.42 : 0.38) : .clear,
                    radius: includeShadow ? (isElevated ? 22 : 18) : 0,
                    x: 0,
                    y: includeShadow ? (isElevated ? 12 : 10) : 0
                )
                .shadow(
                    color: includeShadow ? Color.black.opacity(isElevated ? 0.20 : 0.18) : .clear,
                    radius: includeShadow ? 3 : 0,
                    x: 0,
                    y: includeShadow ? 1 : 0
                )
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            content
                .background(
                    ZStack {
                        VisualEffectBackdrop(
                            material: isLight ? .menu : .hudWindow,
                            blendingMode: .behindWindow,
                            appearance: nsAppearance
                        )
                        obsidianTint
                        diagonalHighlight
                    }
                    .clipShape(shape)
                )
                .clipShape(shape)
                .overlay {
                    if let borderGlow {
                        shape
                            .strokeBorder(borderGlow, lineWidth: 1.0)
                            .allowsHitTesting(false)
                    } else {
                        shape
                            .strokeBorder(rimStroke, lineWidth: 0.8)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .top) {
                    topSpecular
                        .frame(height: 1)
                        .padding(.horizontal, 20)
                        .padding(.top, 0.5)
                        .allowsHitTesting(false)
                }
                .shadow(
                    color: includeShadow ? Color.black.opacity(isElevated ? 0.42 : 0.38) : .clear,
                    radius: includeShadow ? (isElevated ? 22 : 18) : 0,
                    x: 0,
                    y: includeShadow ? (isElevated ? 12 : 10) : 0
                )
                .shadow(
                    color: includeShadow ? Color.black.opacity(isElevated ? 0.20 : 0.18) : .clear,
                    radius: includeShadow ? 3 : 0,
                    x: 0,
                    y: includeShadow ? 1 : 0
                )
        }
    }
}

// MARK: - Main HUD Bar View

private struct TickerHUDMarqueeBarView: View {
    @Bindable var store: TickerStore
    @Bindable var config: TickerConfigStore
    @Bindable var modeStore: TickerHUDModeStore
    @Bindable var deckStore: TickerWidgetDeckStore
    @Bindable var urgencyStore: TickerUrgencyStore
    @Bindable var synthesisStore: TickerAISynthesisStore
    var runtimeState: TickerHUDRuntimeState
    let onSelectItem: (TickerItem) -> Void
    let onDismissItem: (UUID) -> Void
    let onQuickPost: () -> Void
    let onToggleAssistant: () -> Void
    let onToggleUrgency: () -> Void
    let onOpenMissionControl: () -> Void
    let onSelectViewMode: (TickerHUDViewMode) -> Void
    let onHide: () -> Void
    let onRequestLayoutRefresh: () -> Void
    let onBeginEdgeResize: () -> Void
    let onEndEdgeResize: (NSRect) -> Void
    let onAutoHideCollapsedChanged: (Bool) -> Void

    @Environment(\.colorScheme) private var systemColorScheme

    @State private var isHovering = false
    @State private var isHeaderHovered = false
    @State private var isManuallyPaused = false
    @State private var trackWidth: CGFloat = 0
    @State private var marqueeClock = MarqueeClock()
    @State private var calmIndex = 0
    @State private var calmGeneration = 0
    @State private var showGroupedNoise = false
    @State private var isPulsoExpanded = false
    @State private var isAutoHideCollapsed = false
    @State private var autoHideCollapseTask: Task<Void, Never>? = nil
    private enum TickerInboxLens: Equatable {
        case all
        case actions
        case alerts
        case channel(String)
    }

    @State private var activeInlineReplyIDs: Set<UUID> = []
    @State private var hoveredTooltip: String? = nil
    @State private var inboxLens: TickerInboxLens = .all
    @State private var focusCardIndex: Int = 0
    @State private var boardShowsCustomColumns: Bool = false

    private static let warmAmber = Color(red: 0.98, green: 0.72, blue: 0.26)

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
            focusFilter: config.focusFilter,
            appContextFocusChannels: config.appContextFocusChannels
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
        return Array(sorted.prefix(15))
    }

    private var itemsContentHash: String {
        TickerAISynthesisStore.computeContentHash(for: items)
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

    private var filteredInboxItems: [TickerItem] {
        switch inboxLens {
        case .all:
            return inboxPrioritizedItems
        case .actions:
            return inboxPrioritizedItems.filter(\.hasPendingInteraction)
        case .alerts:
            return inboxPrioritizedItems.filter { $0.priority == .breaking || $0.priority == .urgent }
        case .channel(let ch):
            return inboxPrioritizedItems.filter { TickerItem.normalizeChannel($0.channel) == ch }
        }
    }

    private var activeInboxChannels: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in items {
            let norm = TickerItem.normalizeChannel(item.channel)
            if !norm.isEmpty, seen.insert(norm).inserted {
                result.append(norm)
            }
            if result.count >= 6 { break }
        }
        return result
    }

    private var cornerRadius: CGFloat {
        switch modeStore.viewMode {
        case .strip: return CGFloat(config.cornerRadius)
        case .inboxStack, .board, .focus: return 15
        case .calmPill: return 19
        }
    }

    private var isSlim: Bool {
        config.density == .slim
    }

    var body: some View {
        let spec = TickerHUDViewSpec.spec(for: modeStore.viewMode, stripBarHeight: config.density.barHeight)
        let isSpatial = spec.isSpatialIslandSurface
        let isInbox = (modeStore.viewMode == .inboxStack)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            switch modeStore.viewMode {
            case .strip:
                stripModeBody
            case .inboxStack:
                inboxStackModeBody
            case .board:
                boardModeBody
            case .focus:
                focusModeBody
            case .calmPill:
                calmPillModeBody
            }

            // Unified Non-Blocking Left & Right Resize Handles (ALWAYS enabled for Strip, Inbox, Board, Focus!)
            if spec.allowsHorizontalResize {
                HStack(spacing: 0) {
                    TickerSurfaceResizeHandle(
                        handle: .leading,
                        spec: spec,
                        onBegin: onBeginEdgeResize,
                        onEnd: onEndEdgeResize
                    )
                    .frame(width: 7)
                    .frame(maxHeight: .infinity)

                    Spacer(minLength: 0)

                    TickerSurfaceResizeHandle(
                        handle: .trailing,
                        spec: spec,
                        onBegin: onBeginEdgeResize,
                        onEnd: onEndEdgeResize
                    )
                    .frame(width: 7)
                    .frame(maxHeight: .infinity)
                }
            }

            // Unified Non-Blocking Bottom Edge + Bottom-Left & Bottom-Right Diagonal Resize Handles (Spatial views)
            if spec.allowsVerticalResize && !(isInbox && isAutoHideCollapsed) {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        TickerSurfaceResizeHandle(
                            handle: .bottomLeading,
                            spec: spec,
                            onBegin: onBeginEdgeResize,
                            onEnd: onEndEdgeResize
                        )
                        .frame(width: 22, height: 22)

                        TickerSurfaceResizeHandle(
                            handle: .bottom,
                            spec: spec,
                            onBegin: onBeginEdgeResize,
                            onEnd: onEndEdgeResize
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: 8)
                        .frame(maxHeight: 22, alignment: .bottom)

                        ZStack(alignment: .bottomTrailing) {
                            TickerSurfaceResizeHandle(
                                handle: .bottomTrailing,
                                spec: spec,
                                onBegin: onBeginEdgeResize,
                                onEnd: onEndEdgeResize
                            )
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(palette.tertiaryText.opacity(isHovering ? 0.72 : 0.0))
                                .padding(5)
                                .allowsHitTesting(false)
                        }
                        .frame(width: 22, height: 22)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if isSpatial {
                Color.clear
            } else {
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
                .clipShape(shape)
            }
        }
        .overlay {
            if !isSpatial {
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
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if !isSpatial {
                shape
                    .strokeBorder(
                        palette.borderStroke(hovering: isHovering),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            }
        }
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
        }
        .onAppear {
            if modeStore.viewMode == .inboxStack {
                synthesisStore.refreshIfNeeded(for: items)
            }
            updateAutoHideState()
        }
        .onDisappear {
            autoHideCollapseTask?.cancel()
            autoHideCollapseTask = nil
        }
        .onChange(of: itemsContentHash) { _, _ in
            if modeStore.viewMode == .inboxStack {
                synthesisStore.refreshIfNeeded(for: items)
            }
        }
        .onChange(of: modeStore.viewMode) { _, newMode in
            if newMode == .inboxStack {
                synthesisStore.refreshIfNeeded(for: items)
            }
            updateAutoHideState()
            onRequestLayoutRefresh()
        }
        .onChange(of: synthesisStore.isEnabled) { _, enabled in
            if enabled && modeStore.viewMode == .inboxStack {
                synthesisStore.refreshIfNeeded(for: items)
            }
        }
        .onChange(of: isHovering) { _, _ in updateAutoHideState() }
        .onChange(of: isHeaderHovered) { _, _ in updateAutoHideState() }
        .onChange(of: config.autoHideOnIdle) { _, _ in updateAutoHideState() }
        .onChange(of: runtimeState.isInspectOpen) { _, _ in updateAutoHideState() }
        .onChange(of: runtimeState.activeUtilityPopover) { _, _ in updateAutoHideState() }
        .onChange(of: runtimeState.isVoiceListening) { _, _ in updateAutoHideState() }
        .onChange(of: isPulsoExpanded) { _, _ in updateAutoHideState() }
        .onChange(of: activeInlineReplyIDs.isEmpty) { _, _ in updateAutoHideState() }
        .onChange(of: config.density) { _, _ in onRequestLayoutRefresh() }
        .onChange(of: config.position) { _, _ in onRequestLayoutRefresh() }
        .onChange(of: config.cornerRadius) { _, _ in onRequestLayoutRefresh() }
        .onChange(of: config.floatingWidthFraction) { _, _ in onRequestLayoutRefresh() }
        .onChange(of: config.appearanceTheme) { _, _ in onRequestLayoutRefresh() }
    }

    private var canAutoHideCollapseNow: Bool {
        config.autoHideOnIdle
            && modeStore.viewMode == .inboxStack
            && !isHovering
            && !isHeaderHovered
            && !runtimeState.isInspectOpen
            && runtimeState.activeUtilityPopover == nil
            && !runtimeState.isVoiceListening
            && !isPulsoExpanded
            && activeInlineReplyIDs.isEmpty
    }

    private func updateAutoHideState() {
        if !config.autoHideOnIdle || modeStore.viewMode != .inboxStack {
            autoHideCollapseTask?.cancel()
            autoHideCollapseTask = nil
            if isAutoHideCollapsed {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    isAutoHideCollapsed = false
                }
                onAutoHideCollapsedChanged(false)
            }
            return
        }

        if !canAutoHideCollapseNow {
            autoHideCollapseTask?.cancel()
            autoHideCollapseTask = nil
            if isAutoHideCollapsed {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    isAutoHideCollapsed = false
                }
                onAutoHideCollapsedChanged(false)
            }
            return
        }

        guard !isAutoHideCollapsed, autoHideCollapseTask == nil else { return }
        autoHideCollapseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled else { return }
            autoHideCollapseTask = nil
            guard canAutoHideCollapseNow else { return }
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                isAutoHideCollapsed = true
            }
            onAutoHideCollapsedChanged(true)
        }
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

            Rectangle()
                .fill(palette.divider)
                .frame(width: 1, height: max(12, config.density.barHeight * 0.44))

            // ALWAYS-visible HUD Mode Switcher (Strip | Inbox | Pill) + ✨ Assistant + 🔔 Urgency/DND + Hover utilities
            controlCluster
                .padding(.leading, 6)
                .padding(.trailing, isSlim ? 7 : 9)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TickerHeaderDragArea())
    }

    // MARK: - Prism Orbit Spatial Glass AI Inbox (Floating Glass Islands + Calm Hierarchy)

    private var inboxStackModeBody: some View {
        let scopedItems = filteredInboxItems
        let isFiltered = (inboxLens != .all)
        let activeBrief: TickerPulseBrief = {
            if let existing = synthesisStore.currentBrief, existing.contentHash == itemsContentHash {
                return existing
            }
            return synthesisStore.deterministicBrief(for: items)
        }()
        let focusIDSet = Set(activeBrief.focusItemIDs)
        let focusItems: [TickerItem] = activeBrief.focusItemIDs.compactMap { id in
            items.first(where: { $0.id == id })
        }
        let groupedItems: [TickerItem] = inboxPrioritizedItems.filter { !focusIDSet.contains($0.id) }

        return VStack(alignment: .leading, spacing: 9) {
            spatialInboxHeaderCapsule

            if !isAutoHideCollapsed {
                Group {
                    if !items.isEmpty {
                        inboxFilterRibbon
                    }

                    if scopedItems.isEmpty {
                        if items.isEmpty {
                            spatialEmptyStateIsland
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                    .font(.system(size: 20))
                                    .foregroundStyle(palette.tertiaryText)
                                Text("Nenhum item neste filtro")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(palette.primaryText)
                                Button("Mostrar tudo") {
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        inboxLens = .all
                                    }
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(palette.accent.opacity(0.85)))
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(20)
                            .modifier(
                                TickerGlassIsland(
                                    isLight: palette.isLight,
                                    accent: palette.accent,
                                    nsAppearance: palette.nsAppearance
                                )
                            )
                        }
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: config.inboxCompactCards ? 6 : 10) {
                                if !isFiltered {
                                    pulsoIAQuietRibbon(brief: activeBrief)
                                }

                                let batchAckIDs = scopedItems.compactMap {
                                    ($0.interaction?.isSafeBatchAckEligible == true) ? $0.interaction?.interactionID : nil
                                }
                                if batchAckIDs.count >= 2 {
                                    Button {
                                        let res = TickerResponseBroker.shared.commitBatchAcknowledgements(
                                            interactionIDs: batchAckIDs,
                                            store: store
                                        )
                                        let title = res.expiredOrSkippedCount > 0
                                            ? "\(res.confirmedCount) confirmados · \(res.expiredOrSkippedCount) expiraram"
                                            : "\(res.confirmedCount) leituras confirmadas"
                                        ToastHUD.shared.show(
                                            title: title,
                                            subtitle: "Confirmação em lote enviada aos agentes",
                                            symbolName: "checkmark.circle.fill",
                                            accent: MiniBoxTheme.signalGreen
                                        )
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(MiniBoxTheme.signalGreen)
                                            Text("Marcar estas \(batchAckIDs.count) leituras como lidas")
                                                .font(.system(size: 11.5, weight: .medium))
                                                .foregroundStyle(palette.primaryText)
                                            Spacer(minLength: 4)
                                            Text("read_ack")
                                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(palette.tertiaryText)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .modifier(
                                        TickerGlassIsland(
                                            isCapsule: true,
                                            isLight: palette.isLight,
                                            accent: MiniBoxTheme.signalGreen,
                                            nsAppearance: palette.nsAppearance
                                        )
                                    )
                                    .help("Confirma em lote apenas cards read_ack seguros sem campos de entrada")
                                }

                                if !isFiltered && synthesisStore.isEnabled && !config.inboxCompactCards {
                                    if !focusItems.isEmpty {
                                        ForEach(focusItems) { item in
                                            inboxCardOrCompactRow(item)
                                        }
                                    }

                                    if !groupedItems.isEmpty {
                                        groupedNoiseDisclosureSection(items: groupedItems)
                                    }
                                } else {
                                    ForEach(scopedItems) { item in
                                        inboxCardOrCompactRow(item)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                            .padding(.bottom, 8)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }

                    spatialBottomDockPill
                }
                .transition(.opacity)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .topTrailing) {
            spatialHoverTooltipOverlay
        }
        .animation(.easeOut(duration: 0.10), value: hoveredTooltip)
        .animation(.spring(response: 0.24, dampingFraction: 0.86), value: isAutoHideCollapsed)
    }

    @ViewBuilder
    private var spatialHoverTooltipOverlay: some View {
        if let tip = hoveredTooltip, !tip.isEmpty {
            Text(tip)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.isLight ? .white : Color.white.opacity(0.95))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color(red: 0.06, green: 0.065, blue: 0.09).opacity(0.94))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                )
                .shadow(color: .black.opacity(0.32), radius: 8, y: 4)
                .padding(.top, 54)
                .padding(.trailing, 18)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private func inboxCardOrCompactRow(_ item: TickerItem) -> some View {
        if config.inboxCompactCards {
            compactInboxRow(item)
        } else {
            TickerInboxCardView(
                item: item,
                store: store,
                config: config,
                deckStore: deckStore,
                palette: palette,
                onSelectItem: onSelectItem,
                onDismissItem: onDismissItem,
                onInlineReplyActiveChanged: { active in
                    if active {
                        activeInlineReplyIDs.insert(item.id)
                    } else {
                        activeInlineReplyIDs.remove(item.id)
                    }
                }
            )
        }
    }

    /// Flexible 1-line filter & density bar inside Spatial Inbox (lens chips + channel pills + 1-click detach widget + compact toggle).
    private var inboxFilterRibbon: some View {
        let alertsCount = inboxPrioritizedItems.filter { $0.priority == .breaking || $0.priority == .urgent }.count
        return HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    inboxLensPill(
                        title: "Tudo",
                        count: inboxPrioritizedItems.count,
                        accent: palette.accent,
                        active: inboxLens == .all
                    ) {
                        inboxLens = .all
                    }

                    if pendingActionsCount > 0 {
                        inboxLensPill(
                            title: "Ações",
                            count: pendingActionsCount,
                            accent: Self.warmAmber,
                            active: inboxLens == .actions
                        ) {
                            inboxLens = (inboxLens == .actions) ? .all : .actions
                        }
                    }

                    if alertsCount > 0 {
                        inboxLensPill(
                            title: "Alertas",
                            count: alertsCount,
                            accent: TickerTheme.breaking,
                            active: inboxLens == .alerts
                        ) {
                            inboxLens = (inboxLens == .alerts) ? .all : .alerts
                        }
                    }

                    ForEach(activeInboxChannels, id: \.self) { ch in
                        inboxLensPill(
                            title: "#\(ch)",
                            count: nil,
                            accent: palette.accent,
                            active: inboxLens == .channel(ch)
                        ) {
                            inboxLens = (inboxLens == .channel(ch)) ? .all : .channel(ch)
                        }
                    }
                }
                .padding(.vertical, 1)
                .padding(.trailing, 14)
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: 0.90),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )

            if case .channel(let ch) = inboxLens {
                Button {
                    let widget = TickerFloatingWidgetSpec.presetChannel(ch, offsetIndex: deckStore.widgets.count)
                    deckStore.addWidget(widget)
                    onRequestLayoutRefresh()
                    ToastHUD.shared.show(
                        title: "Widget #\(ch) criado",
                        subtitle: "Arraste e redimensione em qualquer tela",
                        symbolName: "rectangle.on.rectangle.angled",
                        accent: palette.accent
                    )
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Widget")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .frame(height: 23)
                    .background(Capsule().fill(palette.accent.opacity(0.85)))
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredTooltip = hovering ? "Destacar #\(ch) como widget flutuante independente" : nil
                }
            }

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    config.inboxCompactCards.toggle()
                }
            } label: {
                Image(systemName: config.inboxCompactCards ? "rectangle.grid.1x2" : "list.bullet")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(config.inboxCompactCards ? palette.accent : palette.secondaryText)
                    .frame(width: 24, height: 23)
                    .background(
                        Capsule().fill(
                            config.inboxCompactCards
                                ? palette.accent.opacity(0.18)
                                : Color.white.opacity(0.06)
                        )
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            config.inboxCompactCards ? palette.accent.opacity(0.42) : Color.white.opacity(0.10),
                            lineWidth: 0.65
                        )
                    )
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                hoveredTooltip = hovering
                    ? (config.inboxCompactCards ? "Modo Compacto · clique para Cards Confortáveis" : "Cards Confortáveis · clique para Lista Compacta")
                    : nil
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .modifier(
            TickerGlassIsland(
                isCapsule: true,
                isLight: palette.isLight,
                accent: palette.accent,
                nsAppearance: palette.nsAppearance
            )
        )
    }

    private func inboxLensPill(
        title: String,
        count: Int?,
        accent: Color,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                action()
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                if let count {
                    Text("\(count)")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .opacity(active ? 0.92 : 0.65)
                }
            }
            .foregroundStyle(active ? .white : palette.secondaryText)
            .padding(.horizontal, 8.5)
            .frame(height: 22)
            .background(
                Capsule().fill(active ? accent.opacity(0.32) : Color.white.opacity(0.05))
            )
            .overlay(
                Capsule().strokeBorder(active ? accent.opacity(0.60) : Color.white.opacity(0.08), lineWidth: 0.65)
            )
        }
        .buttonStyle(.plain)
    }

    private func compactInboxRow(_ item: TickerItem) -> some View {
        let isPending = item.hasPendingInteraction
        let dotColor: Color = isPending
            ? Self.warmAmber
            : (item.priority == .breaking ? TickerTheme.breaking : (item.priority == .urgent ? TickerTheme.urgent : palette.accent))

        return HStack(spacing: 8) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)

            Button {
                onSelectItem(item)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(TickerAILayerEngine.shared.cleanLayer1Title(for: item))
                            .font(.system(size: 12, weight: isPending ? .semibold : .medium))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                        if item.hasRichFullContent {
                            Image(systemName: "doc.plaintext")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(palette.accent.opacity(0.85))
                        }
                        Spacer(minLength: 4)
                    }
                    HStack(spacing: 5) {
                        if !item.source.isEmpty {
                            Text(item.source)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(palette.tertiaryText)
                                .lineLimit(1)
                        }
                        Text("#\(item.channel)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(palette.tertiaryText.opacity(0.8))
                            .lineLimit(1)
                        Text("· \(item.shortAgeLabel)")
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.tertiaryText.opacity(0.7))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isPending, let interaction = item.interaction,
               let firstAction = interaction.actions.first(where: { !$0.requiresInput }) {
                Button {
                    let isLive = TickerResponseBroker.shared.hasLiveListener(for: interaction)
                    let result = TickerResponseBroker.shared.commitResponse(
                        interactionID: interaction.interactionID,
                        actionID: firstAction.id,
                        store: store
                    )
                    switch result {
                    case .committed(let resp):
                        ToastHUD.shared.show(
                            title: isLive
                                ? "✓ Salvo · enviando para \(interaction.provenance) · \(resp.actionLabel)"
                                : "✓ Salvo · aguardando \(interaction.provenance) buscar · \(resp.actionLabel)",
                            subtitle: item.text,
                            symbolName: isLive ? "paperplane.circle.fill" : "checkmark.circle.fill",
                            accent: isLive ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber
                        )
                    case .persistenceFailed(let reason):
                        ToastHUD.shared.show(
                            title: "Erro ao salvar resposta",
                            subtitle: reason,
                            symbolName: "exclamationmark.triangle.fill",
                            accent: MiniBoxTheme.signalRed
                        )
                    default:
                        break
                    }
                } label: {
                    Text(firstAction.label)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.isLight ? .white : Color(white: 0.08))
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(Capsule().fill(palette.isLight ? Color(white: 0.12) : Color.white.opacity(0.92)))
                }
                .buttonStyle(.plain)
            }

            Button {
                onDismissItem(item.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.tertiaryText)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .modifier(
            TickerGlassIsland(
                cornerRadius: 12,
                isLight: palette.isLight,
                accent: isPending ? Self.warmAmber : palette.accent,
                nsAppearance: palette.nsAppearance,
                borderGlow: isPending ? Self.warmAmber.opacity(0.55) : nil
            )
        )
    }

    // MARK: - View #3: Command Board (Parallel Columns: Decisões · Alertas · Feed)

    private var boardModeBody: some View {
        let semanticClusters = TickerAILayerEngine.shared.buildSemanticClusters(for: inboxPrioritizedItems)
        let allConfigured = config.boardColumns
        let visibleColumns: [TickerBoardColumnSpec] = allConfigured.filter { col in
            guard col.isVisible else { return false }
            if config.boardHideEmptyColumns {
                return !inboxPrioritizedItems.filter({ col.filter.matches($0) }).isEmpty
            }
            return true
        }
        let displayedColumns = visibleColumns.isEmpty ? Array(allConfigured.prefix(1)) : visibleColumns

        return VStack(alignment: .leading, spacing: 9) {
            spatialModeHeaderCapsule(
                title: boardShowsCustomColumns ? "Colunas" : "Mapa IA",
                subtitle: boardShowsCustomColumns
                    ? "\(items.count) ativos · \(displayedColumns.count) col"
                    : "\(semanticClusters.count) \(semanticClusters.count == 1 ? "cluster" : "clusters") · \(items.count) itens",
                accent: pendingActionsCount > 0 ? Self.warmAmber : palette.accent
            )

            boardToolbarCapsule

            if !boardShowsCustomColumns {
                // DEFAULT: Dynamic AI Root-Cause Cluster Map (Zero empty dead columns!)
                if semanticClusters.isEmpty {
                    spatialEmptyStateIsland
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 270, maximum: 460), spacing: 10, alignment: .top)],
                            alignment: .leading,
                            spacing: 10
                        ) {
                            ForEach(semanticClusters) { cluster in
                                semanticClusterIsland(cluster)
                            }
                        }
                        .padding(.bottom, 4)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                GeometryReader { geo in
                    let colCount = max(1, displayedColumns.count)
                    let needsHorizontalScroll = geo.size.width < CGFloat(colCount) * 235
                    if needsHorizontalScroll {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 10) {
                                ForEach(displayedColumns) { col in
                                    boardColumnIsland(col)
                                        .frame(width: max(250, min(340, geo.size.width * 0.72)))
                                }
                            }
                            .frame(minHeight: geo.size.height, alignment: .top)
                        }
                    } else {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(displayedColumns) { col in
                                boardColumnIsland(col)
                            }
                        }
                    }
                }
            }

            spatialBottomDockPill
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .topTrailing) {
            spatialHoverTooltipOverlay
        }
        .animation(.easeOut(duration: 0.12), value: hoveredTooltip)
    }

    private func semanticClusterIsland(_ cluster: TickerSemanticCluster) -> some View {
        let clusterItems: [TickerItem] = cluster.itemIDs.compactMap { id in
            inboxPrioritizedItems.first(where: { $0.id == id })
        }
        let accent: Color = cluster.hasPendingAction
            ? Self.warmAmber
            : (cluster.hasCriticalAlert ? TickerTheme.breaking : palette.accent)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: cluster.symbolName)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)

                VStack(alignment: .leading, spacing: 1) {
                    Text(cluster.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    Text(cluster.subtitle)
                        .font(.system(size: 9.8))
                        .foregroundStyle(palette.tertiaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text("\(clusterItems.count)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(accent.opacity(0.16)))

                if let firstChannel = clusterItems.first?.channel {
                    boardColIcon("arrow.up.forward.square", help: "Destacar este cluster como widget flutuante") {
                        let widget = TickerFloatingWidgetSpec(
                            title: cluster.title,
                            channels: cluster.sharedEntity == nil ? [firstChannel] : [],
                            onlyPendingActions: cluster.hasPendingAction,
                            searchQuery: cluster.sharedEntity ?? "",
                            frame: TickerWidgetFrame(
                                x: 64 + Double(deckStore.widgets.count % 4) * 32,
                                y: 160 + Double(deckStore.widgets.count % 4) * 28,
                                width: 370,
                                height: 300
                            )
                        )
                        deckStore.addWidget(widget)
                        onRequestLayoutRefresh()
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.top, 10)

            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 1)
                .padding(.horizontal, 10)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(clusterItems) { item in
                    if config.boardCompactCards {
                        compactInboxRow(item)
                    } else {
                        boardRichCard(item)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .modifier(
            TickerGlassIsland(
                cornerRadius: 15,
                isLight: palette.isLight,
                accent: accent,
                nsAppearance: palette.nsAppearance,
                borderGlow: cluster.hasPendingAction ? Self.warmAmber.opacity(0.45) : nil
            )
        )
    }

    private var boardToolbarCapsule: some View {
        let existingChannels: Set<String> = Set(config.boardColumns.compactMap { col in
            if case .channel(let ch) = col.filter { return ch.lowercased() }
            return nil
        })
        let addableChannels = activeInboxChannels.filter { !existingChannels.contains($0.lowercased()) }

        return HStack(spacing: 6) {
            // Mode switch: ✨ Mapa IA (dynamic clusters) vs Colunas (manual)
            HStack(spacing: 2) {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { boardShowsCustomColumns = false }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9, weight: .semibold))
                        Text("Mapa IA")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(!boardShowsCustomColumns ? palette.primaryText : palette.tertiaryText)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(!boardShowsCustomColumns ? palette.accent.opacity(0.24) : Color.clear))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.easeOut(duration: 0.15)) { boardShowsCustomColumns = true }
                } label: {
                    Text("Colunas")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(boardShowsCustomColumns ? palette.primaryText : palette.tertiaryText)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Capsule().fill(boardShowsCustomColumns ? palette.accent.opacity(0.24) : Color.clear))
                }
                .buttonStyle(.plain)
            }
            .padding(2)
            .background(Capsule().fill(Color.white.opacity(0.05)))

            if !boardShowsCustomColumns {
                Text("Agrupado automaticamente por decisão, IP/entidade correlata e domínio · clique no card para Layer 2")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.tertiaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(config.boardColumns) { col in
                            let colCount = inboxPrioritizedItems.filter { col.filter.matches($0) }.count
                            let accent = boardColumnAccent(for: col.filter)
                            Button {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    config.toggleBoardColumnVisibility(id: col.id)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(col.isVisible ? accent : palette.tertiaryText.opacity(0.45))
                                        .frame(width: 5, height: 5)
                                    Text(col.title)
                                        .font(.system(size: 10.5, weight: col.isVisible ? .semibold : .medium))
                                        .foregroundStyle(col.isVisible ? palette.primaryText : palette.tertiaryText)
                                        .lineLimit(1)
                                    Text("\(colCount)")
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(col.isVisible ? accent : palette.tertiaryText)
                                }
                                .padding(.horizontal, 8.5)
                                .frame(height: 23)
                                .background(
                                    Capsule().fill(col.isVisible ? accent.opacity(0.14) : Color.white.opacity(0.035))
                                )
                                .overlay(
                                    Capsule().strokeBorder(
                                        col.isVisible ? accent.opacity(0.32) : Color.white.opacity(0.08),
                                        lineWidth: 0.75
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                hoveredTooltip = hovering ? (col.isVisible ? "Ocultar coluna \(col.title)" : "Mostrar coluna \(col.title)") : nil
                            }
                        }

                        ForEach(addableChannels, id: \.self) { ch in
                            Button {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    config.addBoardChannelColumn(ch)
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 8.5, weight: .bold))
                                    Text("#\(ch)")
                                        .font(.system(size: 10, weight: .medium))
                                }
                                .foregroundStyle(palette.secondaryText)
                                .padding(.horizontal, 8)
                                .frame(height: 23)
                                .background(Capsule().fill(Color.white.opacity(0.045)))
                                .overlay(
                                    Capsule().strokeBorder(Color.white.opacity(0.10), style: StrokeStyle(lineWidth: 0.75, dash: [2.5, 2.5]))
                                )
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                hoveredTooltip = hovering ? "Adicionar coluna #\(ch) ao Board" : nil
                            }
                        }
                    }
                    .padding(.vertical, 1)
                    .padding(.trailing, 14)
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0.0),
                            .init(color: .black, location: 0.92),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )

                // 1-click Hide Empty Columns toggle
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        config.boardHideEmptyColumns.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: config.boardHideEmptyColumns ? "eye.slash.fill" : "eye")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Vazias")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(config.boardHideEmptyColumns ? palette.primaryText : palette.secondaryText)
                    .padding(.horizontal, 8.5)
                    .frame(height: 23)
                    .background(
                        Capsule().fill(config.boardHideEmptyColumns ? palette.accent.opacity(0.24) : Color.white.opacity(0.05))
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            config.boardHideEmptyColumns ? palette.accent.opacity(0.45) : Color.white.opacity(0.10),
                            lineWidth: 0.75
                        )
                    )
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredTooltip = hovering ? (config.boardHideEmptyColumns ? "Mostrar colunas vazias" : "Ocultar colunas vazias automaticamente") : nil
                }
            }

            // Compact vs Expanded cards
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    config.boardCompactCards.toggle()
                }
            } label: {
                Image(systemName: config.boardCompactCards ? "rectangle.grid.1x2" : "list.bullet")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(config.boardCompactCards ? palette.accent : palette.secondaryText)
                    .frame(width: 24, height: 23)
                    .background(
                        Circle().fill(config.boardCompactCards ? palette.accent.opacity(0.18) : Color.white.opacity(0.05))
                    )
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                hoveredTooltip = hovering ? (config.boardCompactCards ? "Cards completos (2 linhas + ações)" : "Cards compactos (lista densa)") : nil
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .modifier(
            TickerGlassIsland(
                isCapsule: true,
                isLight: palette.isLight,
                accent: palette.accent,
                nsAppearance: palette.nsAppearance
            )
        )
    }

    private func boardColumnAccent(for filter: TickerBoardColumnFilter) -> Color {
        switch filter {
        case .pendingActions: return Self.warmAmber
        case .alerts: return TickerTheme.breaking
        case .feed, .all, .channel: return palette.accent
        }
    }

    private func boardColumnIsland(_ col: TickerBoardColumnSpec) -> some View {
        let columnItems = inboxPrioritizedItems.filter { col.filter.matches($0) }
        let accent = boardColumnAccent(for: col.filter)
        let colIndex = config.boardColumns.firstIndex(where: { $0.id == col.id }) ?? 0
        let canMoveLeft = colIndex > 0
        let canMoveRight = colIndex < config.boardColumns.count - 1
        let isRemovableCustom: Bool = {
            if case .channel = col.filter { return true }
            return false
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: col.filter.defaultSymbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
                Text(col.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)

                Text("\(columnItems.count)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(columnItems.isEmpty ? palette.tertiaryText : accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(columnItems.isEmpty ? Color.white.opacity(0.05) : accent.opacity(0.16)))

                Spacer(minLength: 4)

                HStack(spacing: 2) {
                    if canMoveLeft {
                        boardColIcon("chevron.left", help: "Mover coluna para esquerda") {
                            withAnimation(.easeOut(duration: 0.16)) {
                                config.moveBoardColumn(id: col.id, delta: -1)
                            }
                        }
                    }
                    if canMoveRight {
                        boardColIcon("chevron.right", help: "Mover coluna para direita") {
                            withAnimation(.easeOut(duration: 0.16)) {
                                config.moveBoardColumn(id: col.id, delta: 1)
                            }
                        }
                    }
                    boardColIcon("arrow.up.forward.square", help: "Destacar coluna como widget flutuante") {
                        detachBoardColumnToWidget(col)
                    }
                    if config.boardColumns.filter(\.isVisible).count > 1 {
                        boardColIcon("xmark", help: isRemovableCustom ? "Remover coluna" : "Ocultar coluna") {
                            withAnimation(.easeOut(duration: 0.16)) {
                                if isRemovableCustom {
                                    config.removeBoardColumn(id: col.id)
                                } else {
                                    config.toggleBoardColumnVisibility(id: col.id)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.top, 10)

            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 1)
                .padding(.horizontal, 10)

            if columnItems.isEmpty {
                VStack(spacing: 6) {
                    Spacer(minLength: 12)
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 16))
                        .foregroundStyle(palette.tertiaryText.opacity(0.6))
                    Text(col.filter.emptyMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.tertiaryText)
                    Spacer(minLength: 12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(columnItems) { item in
                            if config.boardCompactCards {
                                compactInboxRow(item)
                            } else {
                                boardRichCard(item)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(
            TickerGlassIsland(
                cornerRadius: 16,
                isLight: palette.isLight,
                accent: accent,
                nsAppearance: palette.nsAppearance,
                borderGlow: (!columnItems.isEmpty && accent == Self.warmAmber) ? Self.warmAmber.opacity(0.45) : nil
            )
        )
    }

    private func boardColIcon(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(palette.tertiaryText)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.white.opacity(0.04)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredTooltip = hovering ? help : nil
        }
    }

    private func detachBoardColumnToWidget(_ col: TickerBoardColumnSpec) {
        let offset = deckStore.widgets.count
        let widget: TickerFloatingWidgetSpec
        switch col.filter {
        case .pendingActions:
            widget = .presetActions(offsetIndex: offset)
        case .alerts:
            widget = TickerFloatingWidgetSpec(
                title: col.title,
                priorities: [.breaking, .urgent],
                accentHex: "#E04F40",
                frame: TickerWidgetFrame(
                    x: 64 + Double(offset % 4) * 32,
                    y: 160 + Double(offset % 4) * 28,
                    width: 360,
                    height: 290
                )
            )
        case .channel(let ch):
            widget = .presetChannel(ch, offsetIndex: offset)
        case .feed, .all:
            widget = TickerFloatingWidgetSpec(
                title: col.title,
                frame: TickerWidgetFrame(
                    x: 64 + Double(offset % 4) * 32,
                    y: 160 + Double(offset % 4) * 28,
                    width: 360,
                    height: 290
                )
            )
        }
        deckStore.addWidget(widget)
        onRequestLayoutRefresh()
        ToastHUD.shared.show(
            title: "Widget '\(col.title)' destacado",
            subtitle: "Arraste e redimensione em qualquer tela",
            symbolName: "rectangle.on.rectangle.angled",
            accent: palette.accent
        )
    }

    private func boardRichCard(_ item: TickerItem) -> some View {
        let isPending = item.hasPendingInteraction
        let isAlert = item.priority == .breaking || item.priority == .urgent
        let dotColor: Color = isPending ? Self.warmAmber : (isAlert ? TickerTheme.breaking : palette.accent)
        let actions = item.interaction?.actions ?? []

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5.5, height: 5.5)
                Text(item.source.isEmpty ? "#\(item.channel)" : item.source)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
                if !item.channel.isEmpty {
                    Text("#\(item.channel)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(palette.tertiaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(item.shortAgeLabel)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(palette.tertiaryText)
                Button {
                    onDismissItem(item.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryText)
                        .frame(width: 16, height: 16)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }

            Text(TickerAILayerEngine.shared.cleanLayer1Title(for: item))
                .font(.system(size: 12.2, weight: isPending ? .semibold : .medium))
                .foregroundStyle(palette.primaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Text(TickerAILayerEngine.shared.cleanLayer1Takeaway(for: item))
                .font(.system(size: 10.6))
                .foregroundStyle(palette.secondaryText)
                .lineLimit(1)

            if isPending, let interaction = item.interaction, !actions.isEmpty {
                HStack(spacing: 5) {
                    ForEach(Array(actions.prefix(2).enumerated()), id: \.element.id) { idx, action in
                        let isPrimary = idx == 0 && action.style != .destructive
                        Button {
                            if action.requiresInput {
                                onSelectItem(item)
                            } else {
                                let isLive = TickerResponseBroker.shared.hasLiveListener(for: interaction)
                                let result = TickerResponseBroker.shared.commitResponse(
                                    interactionID: interaction.interactionID,
                                    actionID: action.id,
                                    inputText: nil,
                                    store: store
                                )
                                switch result {
                                case .committed(let resp):
                                    ToastHUD.shared.show(
                                        title: isLive
                                            ? "✓ Salvo · enviando para \(interaction.provenance) · \(resp.actionLabel)"
                                            : "✓ Salvo · aguardando \(interaction.provenance) buscar · \(resp.actionLabel)",
                                        subtitle: item.text,
                                        symbolName: isLive ? "paperplane.circle.fill" : "checkmark.circle.fill",
                                        accent: isLive ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber
                                    )
                                case .persistenceFailed(let reason):
                                    ToastHUD.shared.show(
                                        title: "Erro ao salvar resposta",
                                        subtitle: reason,
                                        symbolName: "exclamationmark.triangle.fill",
                                        accent: MiniBoxTheme.signalRed
                                    )
                                default:
                                    break
                                }
                            }
                        } label: {
                            Text(action.label)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(isPrimary ? Color(white: 0.08) : palette.primaryText)
                                .lineLimit(1)
                                .padding(.horizontal, 9)
                                .frame(height: 22)
                                .background(
                                    Capsule().fill(isPrimary ? Color.white.opacity(0.92) : Color.white.opacity(0.09))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isPending ? Self.warmAmber.opacity(0.08) : Color.white.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(isPending ? Self.warmAmber.opacity(0.32) : Color.white.opacity(0.08), lineWidth: 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onTapGesture {
            onSelectItem(item)
        }
    }

    // MARK: - View #4: Zen Focus (1 Card at a Time · Filtered & Keyboard-Navigable)

    private var focusModeBody: some View {
        let queue = filteredInboxItems
        let safeIndex = queue.isEmpty ? 0 : min(max(focusCardIndex, 0), queue.count - 1)
        let currentItem: TickerItem? = queue.isEmpty ? nil : queue[safeIndex]

        return VStack(alignment: .leading, spacing: 9) {
            spatialModeHeaderCapsule(
                title: "Focus",
                subtitle: queue.isEmpty ? "Zero fila" : "\(safeIndex + 1) de \(queue.count)",
                accent: currentItem?.hasPendingInteraction == true ? Self.warmAmber : palette.accent
            )

            if !items.isEmpty {
                inboxFilterRibbon
            }

            if let item = currentItem {
                ScrollView(.vertical, showsIndicators: false) {
                    TickerInboxCardView(
                        item: item,
                        store: store,
                        config: config,
                        deckStore: deckStore,
                        palette: palette,
                        onSelectItem: onSelectItem,
                        onDismissItem: { id in
                            onDismissItem(id)
                            if focusCardIndex >= max(0, queue.count - 2) {
                                focusCardIndex = max(0, queue.count - 2)
                            }
                        },
                        onInlineReplyActiveChanged: { active in
                            if active {
                                activeInlineReplyIDs.insert(item.id)
                            } else {
                                activeInlineReplyIDs.remove(item.id)
                            }
                        }
                    )
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            focusCardIndex = (safeIndex - 1 + queue.count) % queue.count
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .bold))
                            Text("Anterior")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(queue.count > 1 ? palette.primaryText : palette.tertiaryText)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(Color.white.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                    .disabled(queue.count <= 1)

                    Spacer(minLength: 4)

                    Text("\(safeIndex + 1) / \(queue.count)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.secondaryText)

                    Spacer(minLength: 4)

                    SpatialCapsuleIconButton(
                        symbol: "sparkles",
                        tint: palette.accent,
                        isActive: runtimeState.activeUtilityPopover == .assistant,
                        palette: palette,
                        help: "Configurar HUD (Visualizações, Widgets e Sons)",
                        onHoverTooltip: { hoveredTooltip = $0 }
                    ) {
                        onToggleAssistant()
                    }

                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            focusCardIndex = (safeIndex + 1) % queue.count
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Próximo")
                                .font(.system(size: 11, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(queue.count > 1 ? (palette.isLight ? .white : Color(white: 0.08)) : palette.tertiaryText)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(
                            Capsule().fill(
                                queue.count > 1
                                    ? (palette.isLight ? Color(white: 0.12) : Color.white.opacity(0.92))
                                    : Color.white.opacity(0.05)
                            )
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(queue.count <= 1)
                }
                .padding(.horizontal, 10)
                .frame(height: 40)
                .modifier(
                    TickerGlassIsland(
                        isCapsule: true,
                        isLight: palette.isLight,
                        accent: palette.accent,
                        nsAppearance: palette.nsAppearance
                    )
                )
            } else {
                spatialEmptyStateIsland
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                spatialBottomDockPill
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .topTrailing) {
            spatialHoverTooltipOverlay
        }
        .animation(.easeOut(duration: 0.10), value: hoveredTooltip)
        .onKeyPress(.leftArrow) {
            guard queue.count > 1 else { return .ignored }
            focusCardIndex = (safeIndex - 1 + queue.count) % queue.count
            return .handled
        }
        .onKeyPress(.rightArrow) {
            guard queue.count > 1 else { return .ignored }
            focusCardIndex = (safeIndex + 1) % queue.count
            return .handled
        }
    }

    private func spatialModeHeaderCapsule(title: String, subtitle: String, accent: Color) -> some View {
        let statusColor: Color = urgencyStore.dndEnabled ? palette.tertiaryText : accent
        return HStack(spacing: 7) {
            DragGripDots(color: palette.tertiaryText.opacity((isHeaderHovered || isHovering) ? 0.85 : 0.35))
                .frame(width: 9, height: 12)
                .allowsHitTesting(false)

            Circle()
                .fill(statusColor)
                .frame(width: 6.5, height: 6.5)
                .shadow(color: statusColor.opacity(0.55), radius: 3)
                .allowsHitTesting(false)

            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .allowsHitTesting(false)

            Text(subtitle)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.tertiaryText)
                .lineLimit(1)
                .allowsHitTesting(false)

            Spacer(minLength: 6)

            hudModeSwitcher(compact: true)

            SpatialCapsuleIconButton(
                symbol: urgencyStore.dndEnabled ? "bell.slash.fill" : "bell.fill",
                tint: urgencyStore.dndEnabled ? Self.warmAmber : palette.secondaryText,
                isActive: runtimeState.activeUtilityPopover == .urgency,
                palette: palette,
                help: "Urgência, Sons & DND",
                onHoverTooltip: { hoveredTooltip = $0 }
            ) {
                onToggleUrgency()
            }

            SpatialCapsuleIconButton(
                symbol: "xmark",
                tint: palette.secondaryText,
                isActive: false,
                palette: palette,
                help: "Ocultar Ticker HUD (⌥⇧⌘T)",
                onHoverTooltip: { hoveredTooltip = $0 }
            ) {
                onHide()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .frame(maxWidth: .infinity)
        .background(TickerHeaderDragArea())
        .modifier(
            TickerGlassIsland(
                isCapsule: true,
                isLight: palette.isLight,
                accent: palette.accent,
                nsAppearance: palette.nsAppearance
            )
        )
        .onHover { hovering in
            isHeaderHovered = hovering
        }
    }

    private var spatialInboxHeaderCapsule: some View {
        let statusColor: Color = urgencyStore.dndEnabled
            ? palette.tertiaryText
            : (pendingActionsCount > 0 ? Self.warmAmber : MiniBoxTheme.signalGreen)

        return HStack(spacing: 7) {
            DragGripDots(color: palette.tertiaryText.opacity((isHeaderHovered || isHovering) ? 0.85 : (isAutoHideCollapsed ? 0.45 : 0.0)))
                .frame(width: 9, height: 12)
                .animation(.easeOut(duration: 0.14), value: isHeaderHovered || isHovering || isAutoHideCollapsed)
                .allowsHitTesting(false)

            Circle()
                .fill(statusColor)
                .frame(width: 6.5, height: 6.5)
                .shadow(color: statusColor.opacity(0.55), radius: 3)
                .allowsHitTesting(false)

            Text("Inbox")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .allowsHitTesting(false)

            if pendingActionsCount > 0 {
                Text("\(pendingActionsCount) \(pendingActionsCount == 1 ? "pendente" : "pendentes")")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Self.warmAmber)
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }

            Spacer(minLength: 6)

            // Direct 1-click mode switcher (Strip | Inbox | Pill) — pure SwiftUI buttons work 100% reliably on nonactivatingPanel!
            hudModeSwitcher(compact: true)

            // 1-click Auto-Hide on Hover toggle (pin open vs auto-collapse into draggable 36pt pill)
            SpatialCapsuleIconButton(
                symbol: config.autoHideOnIdle ? "eye.slash.fill" : "pin.fill",
                tint: config.autoHideOnIdle ? palette.accent : palette.secondaryText,
                isActive: config.autoHideOnIdle,
                palette: palette,
                help: config.autoHideOnIdle ? "Auto-Hide ativo — clique para fixar aberto" : "Fixar aberto — clique para ativar Auto-Hide",
                onHoverTooltip: { hoveredTooltip = $0 }
            ) {
                config.autoHideOnIdle.toggle()
            }

            SpatialCapsuleIconButton(
                symbol: urgencyStore.dndEnabled ? "bell.slash.fill" : "bell.fill",
                tint: urgencyStore.dndEnabled
                    ? Self.warmAmber
                    : (runtimeState.activeUtilityPopover == .urgency ? palette.accent : palette.secondaryText),
                isActive: runtimeState.activeUtilityPopover == .urgency,
                palette: palette,
                help: urgencyStore.dndEnabled
                    ? "Não Perturbe ativo — Urgência, Sons & DND"
                    : "Urgência, Sons & Não Perturbe (DND)",
                onHoverTooltip: { hoveredTooltip = $0 }
            ) {
                onToggleUrgency()
            }
            .contextMenu {
                Button(urgencyStore.dndEnabled ? "Desativar Não Perturbe (DND)" : "Ativar Não Perturbe (DND)") {
                    urgencyStore.dndEnabled.toggle()
                }
                Button("Abrir Regras de Urgência & Sons") {
                    onToggleUrgency()
                }
            }

            SpatialCapsuleIconButton(
                symbol: "xmark",
                tint: palette.secondaryText,
                isActive: false,
                palette: palette,
                help: "Ocultar Ticker HUD (⌥⇧⌘T)",
                onHoverTooltip: { hoveredTooltip = $0 }
            ) {
                onHide()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .frame(maxWidth: .infinity)
        .background(TickerHeaderDragArea())
        .modifier(
            TickerGlassIsland(
                isCapsule: true,
                isLight: palette.isLight,
                accent: palette.accent,
                nsAppearance: palette.nsAppearance
            )
        )
        .onHover { hovering in
            isHeaderHovered = hovering
        }
    }

    private var spatialEmptyStateIsland: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 22))
                .foregroundStyle(MiniBoxTheme.signalGreen)
            VStack(spacing: 3) {
                Text("Tudo tranquilo")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                Text("Nenhuma ação pendente ou alerta ativo.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.secondaryText)
            }
            Button {
                onOpenMissionControl()
            } label: {
                Text("Abrir Mission Control")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background(Capsule().fill(Color.white.opacity(palette.isLight ? 0.55 : 0.08)))
                    .overlay(Capsule().strokeBorder(palette.divider, lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .modifier(
            TickerGlassIsland(
                cornerRadius: 15,
                isLight: palette.isLight,
                accent: palette.accent,
                nsAppearance: palette.nsAppearance
            )
        )
    }

    private func pulsoIAQuietRibbon(brief: TickerPulseBrief) -> some View {
        let scale = CGFloat(config.readingScale)
        let dotColor: Color = synthesisStore.isSynthesizing
            ? palette.accent
            : (brief.isAIGenerated ? MiniBoxTheme.signalGreen : palette.tertiaryText)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        isPulsoExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 5, height: 5)
                            .shadow(color: dotColor.opacity(brief.isAIGenerated ? 0.55 : 0), radius: 2.5)

                        Text(brief.headline)
                            .font(.system(size: 12.5, weight: .medium, design: config.fontStyle.fontDesign))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(isPulsoExpanded ? 4 : 2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 4)

                        Image(systemName: isPulsoExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(palette.tertiaryText)
                            .fixedSize()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isPulsoExpanded ? "Recolher Pulso IA" : "Expandir síntese Pulso IA")

                // Tiny Pulso | Tudo pill on trailing edge
                HStack(spacing: 1) {
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                            synthesisStore.isEnabled = true
                        }
                    } label: {
                        Text("Pulso")
                            .font(.system(size: 9.5, weight: synthesisStore.isEnabled ? .semibold : .medium))
                            .foregroundStyle(synthesisStore.isEnabled ? palette.primaryText : palette.tertiaryText)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule().fill(
                                    synthesisStore.isEnabled
                                        ? (palette.isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.14))
                                        : Color.clear
                                )
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                            synthesisStore.isEnabled = false
                        }
                    } label: {
                        Text("Tudo")
                            .font(.system(size: 9.5, weight: !synthesisStore.isEnabled ? .semibold : .medium))
                            .foregroundStyle(!synthesisStore.isEnabled ? palette.primaryText : palette.tertiaryText)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule().fill(
                                    !synthesisStore.isEnabled
                                        ? (palette.isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.14))
                                        : Color.clear
                                )
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(1.5)
                .background(Capsule().fill(palette.subtleSurface))
                .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            if isPulsoExpanded {
                VStack(alignment: .leading, spacing: 7) {
                    Text(brief.humanSummary)
                        .font(.system(size: 11.5 * scale))
                        .foregroundStyle(palette.secondaryText)
                        .lineSpacing(3.5)
                        .fixedSize(horizontal: false, vertical: true)

                    if let recommended = brief.recommendedAction, !recommended.isEmpty {
                        HStack(alignment: .top, spacing: 5) {
                            Text("↳")
                                .font(.system(size: 11.5 * scale, weight: .semibold))
                                .foregroundStyle(palette.accent)
                            Text(recommended)
                                .font(.system(size: 11.5 * scale, weight: .medium))
                                .foregroundStyle(palette.primaryText.opacity(0.92))
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(synthesisStore.isSynthesizing ? "Sintetizando…" : (brief.isAIGenerated ? synthesisStore.lastModelBadge : "Instant"))
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(palette.tertiaryText)

                        Spacer()

                        Button {
                            synthesisStore.refreshIfNeeded(for: items, force: true)
                        } label: {
                            HStack(spacing: 3.5) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 9, weight: .semibold))
                                Text("Atualizar")
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .foregroundStyle(palette.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .help("Re-sintetizar Pulso IA agora")
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(
            TickerGlassIsland(
                cornerRadius: 13,
                isLight: palette.isLight,
                accent: palette.accent,
                nsAppearance: palette.nsAppearance
            )
        )
    }

    private func groupedNoiseDisclosureSection(items groupedItems: [TickerItem]) -> some View {
        let distinctChannels = Array(NSOrderedSet(array: groupedItems.map { "#\($0.channel)" })) as? [String] ?? []
        let channelSummary = distinctChannels.prefix(3).joined(separator: ", ")
            + (distinctChannels.count > 3 ? " +\(distinctChannels.count - 3)" : "")

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    showGroupedNoise.toggle()
                }
            } label: {
                HStack(spacing: 7) {
                    Text(showGroupedNoise ? "−" : "＋")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)

                    Text("\(groupedItems.count) \(groupedItems.count == 1 ? "atualização" : "atualizações")")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.primaryText.opacity(0.90))

                    if !channelSummary.isEmpty {
                        Text("· \(channelSummary)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(palette.tertiaryText)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: showGroupedNoise ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryText)
                }
                .padding(.horizontal, 13)
                .frame(height: 32)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .modifier(
                TickerGlassIsland(
                    isCapsule: true,
                    isLight: palette.isLight,
                    accent: palette.accent,
                    nsAppearance: palette.nsAppearance
                )
            )

            if showGroupedNoise {
                VStack(spacing: 0) {
                    ForEach(Array(groupedItems.enumerated()), id: \.element.id) { index, item in
                        SpatialNoiseRowView(
                            item: item,
                            palette: palette,
                            onSelect: { onSelectItem(item) },
                            onDismiss: { onDismissItem(item.id) }
                        )
                        if index < groupedItems.count - 1 {
                            Rectangle()
                                .fill(palette.divider.opacity(0.55))
                                .frame(height: 0.5)
                                .padding(.horizontal, 12)
                        }
                    }
                }
                .padding(.vertical, 4)
                .modifier(
                    TickerGlassIsland(
                        cornerRadius: 13,
                        isLight: palette.isLight,
                        accent: palette.accent,
                        nsAppearance: palette.nsAppearance
                    )
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var spatialBottomDockPill: some View {
        let isAssistantOpen = (runtimeState.activeUtilityPopover == .assistant)

        return HStack(spacing: 6) {
            Button {
                onToggleAssistant()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.accent)

                    Text("Perguntar / Configurar HUD…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Abrir Assistente de HUD (voz ou texto)")

            SpatialCapsuleIconButton(
                symbol: "shield.lefthalf.filled",
                tint: palette.secondaryText,
                isActive: false,
                palette: palette,
                help: "Abrir Mission Control",
                onHoverTooltip: { hoveredTooltip = $0 }
            ) {
                onOpenMissionControl()
            }

            SpatialCapsuleIconButton(
                symbol: "mic.fill",
                tint: isAssistantOpen ? palette.accent : palette.secondaryText,
                isActive: isAssistantOpen,
                palette: palette,
                help: "Comando por voz no Assistente de HUD",
                onHoverTooltip: { hoveredTooltip = $0 }
            ) {
                onToggleAssistant()
            }

            Button {
                if let topItem = inboxPrioritizedItems.first {
                    openTickerItemInPiQuickChat(topItem)
                } else {
                    _ = MiniBoxHandoff.shared.openQuickChatWithContext(
                        prompt: "Olá Pi! Estou no Ticker Inbox sem alertas pendentes. Como podemos avançar agora?",
                        title: "Ticker Inbox · Pi",
                        workspacePath: nil
                    )
                }
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: "bolt.horizontal.fill")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("Pi")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(palette.isLight ? .white : Color(white: 0.08))
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(
                    Capsule().fill(palette.isLight ? Color(white: 0.12) : Color.white.opacity(0.92))
                )
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                hoveredTooltip = hovering ? "Abrir Quick Chat (⚡ Pi) com foco no topo do Inbox" : nil
            }
            .help("Abrir Quick Chat (⚡ Pi) com foco no topo do Inbox")
        }
        .padding(.leading, 13)
        .padding(.trailing, 7)
        .frame(height: 40)
        .frame(maxWidth: .infinity)
        .modifier(
            TickerGlassIsland(
                isCapsule: true,
                isLight: palette.isLight,
                accent: palette.accent,
                nsAppearance: palette.nsAppearance,
                borderGlow: isAssistantOpen ? palette.accent.opacity(0.60) : nil
            )
        )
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
                .allowsHitTesting(false)

            Button {
                if !items.isEmpty {
                    withAnimation(.easeOut(duration: 0.16)) {
                        onSelectViewMode(.inboxStack)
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

            Spacer(minLength: 4)

            hudModeSwitcher(compact: true)
            assistantTriggerButton(size: 20)
            urgencyTriggerButton(size: 20)
            hudIconButton(
                symbol: "xmark",
                size: 20,
                help: "Ocultar Ticker HUD (⌥⇧⌘T)"
            ) {
                onHide()
            }
            .opacity(isHovering ? 1.0 : 0.45)
            .animation(.easeOut(duration: 0.14), value: isHovering)
            .fixedSize()
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TickerHeaderDragArea())
    }

    // MARK: - Always-Visible Tactile Mode Switcher + Assistant ✨ + Urgency 🔔

    private func hudModeSwitcher(compact: Bool) -> some View {
        let pillHeight: CGFloat = compact ? 20 : (isSlim ? 19 : 22)
        return HStack(spacing: 1.5) {
            ForEach(TickerHUDViewMode.allCases) { mode in
                let isSelected = modeStore.viewMode == mode
                let showInboxBadge = (mode == .inboxStack && pendingActionsCount > 0)

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        onSelectViewMode(mode)
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(mode.shortLabel)
                            .font(.system(size: compact ? 9.5 : (isSlim ? 9 : 10), weight: isSelected ? .bold : .semibold))
                            .lineLimit(1)

                        if showInboxBadge {
                            Text("\(pendingActionsCount)")
                                .font(.system(size: 8.5, weight: .black, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 0.5)
                                .background(Capsule().fill(MiniBoxTheme.vermilion))
                        }
                    }
                    .foregroundStyle(
                        isSelected
                            ? .white
                            : (showInboxBadge ? MiniBoxTheme.vermilion : palette.secondaryText)
                    )
                    .padding(.horizontal, compact ? 6 : 7.5)
                    .frame(height: pillHeight)
                    .background(
                        Capsule().fill(
                            isSelected
                                ? palette.accent
                                : (showInboxBadge ? MiniBoxTheme.vermilion.opacity(0.14) : Color.clear)
                        )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Alternar para \(mode.displayName)")
                .onHover { hovering in
                    hoveredTooltip = hovering ? "Modo \(mode.displayName)" : nil
                }
            }
        }
        .padding(2)
        .background(Capsule().fill(palette.subtleSurface))
        .overlay(Capsule().strokeBorder(palette.divider, lineWidth: 0.65))
        .fixedSize()
    }

    private func assistantTriggerButton(size: CGFloat) -> some View {
        let isOpen = runtimeState.activeUtilityPopover == .assistant
        return Button {
            onToggleAssistant()
        } label: {
            Image(systemName: "sparkles")
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundStyle(isOpen ? .white : palette.accent)
                .frame(width: size, height: size)
                .background(
                    Circle().fill(
                        isOpen
                            ? palette.accent
                            : palette.accent.opacity(palette.isLight ? 0.14 : 0.18)
                    )
                )
        }
        .buttonStyle(.plain)
        .help("Assistente de HUD — configurar layout, filtros, presets e sons com IA")
    }

    private func urgencyTriggerButton(size: CGFloat) -> some View {
        let isOpen = runtimeState.activeUtilityPopover == .urgency
        let isDND = urgencyStore.dndEnabled
        return Button {
            onToggleUrgency()
        } label: {
            Image(systemName: isDND ? "bell.slash.fill" : "bell.fill")
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(
                    isOpen ? .white : (isDND ? TickerTheme.urgent : palette.secondaryText)
                )
                .frame(width: size, height: size)
                .background(
                    Circle().fill(
                        isOpen
                            ? (isDND ? TickerTheme.urgent : palette.accent)
                            : (isDND ? TickerTheme.urgent.opacity(0.18) : palette.subtleSurface)
                    )
                )
        }
        .buttonStyle(.plain)
        .help(
            isDND
                ? "Não Perturbe ativo — clique para abrir Urgência, Sons & DND"
                : "Urgência, Sons & DND — clique para ajustar regras ou ativar Não Perturbe"
        )
        .contextMenu {
            Button(isDND ? "Desativar Não Perturbe (DND)" : "Ativar Não Perturbe (DND)") {
                urgencyStore.dndEnabled.toggle()
            }
            Button("Abrir Regras de Urgência & Sons") {
                onToggleUrgency()
            }
        }
    }

    // MARK: - Left Grip & Refined Status Indicator

    private var leadingCluster: some View {
        HStack(spacing: isSlim ? 6 : 7) {
            // Subtle 6-dot drag grip — entire leadingCluster background is immediately draggable!
            DragGripDots(color: palette.tertiaryText.opacity(isHovering ? 0.95 : 0.55))
                .frame(width: 10, height: 14)
                .allowsHitTesting(false)

            // Refined status indicator dot
            let statusColor: Color = hasBreaking
                ? TickerTheme.breaking
                : (effectivePaused ? TickerTheme.urgent : palette.accent)

            Circle()
                .fill(statusColor)
                .frame(width: isSlim ? 5.5 : 6.5, height: isSlim ? 5.5 : 6.5)
                .shadow(color: statusColor.opacity(hasBreaking ? 0.72 : 0.42), radius: hasBreaking ? 4 : 2.5)
                .allowsHitTesting(false)

            if !isSlim {
                Text(effectivePaused ? "PAUSED" : (hasBreaking ? "ALERT" : "LIVE"))
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .tracking(0.85)
                    .foregroundStyle(palette.secondaryText)
                    .allowsHitTesting(false)
            }

            if pendingActionsCount > 0 {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        onSelectViewMode(.inboxStack)
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 8, weight: .bold))
                        Text(pendingActionsCount == 1 ? "1 AÇÃO" : "\(pendingActionsCount) AÇÕES")
                            .font(.system(size: 8.5, weight: .black, design: .monospaced))
                            .tracking(0.3)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(MiniBoxTheme.vermilion)
                            .shadow(color: MiniBoxTheme.vermilion.opacity(0.55), radius: 3)
                    )
                    .fixedSize()
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Abrir AI Inbox Stack (\(pendingActionsCount) ação(ões) pendente(s))")
            } else if !items.isEmpty {
                Text("\(items.count)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(palette.accent.opacity(palette.isLight ? 0.14 : 0.16)))
                    .fixedSize()
                    .allowsHitTesting(false)
            }
        }
        .padding(.vertical, 4)
        .background(TickerHeaderDragArea())
        .fixedSize()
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
                    onOpenInbox: {
                        withAnimation(.easeOut(duration: 0.16)) {
                            onSelectViewMode(.inboxStack)
                        }
                    },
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
                    onOpenInbox: {
                        withAnimation(.easeOut(duration: 0.16)) {
                            onSelectViewMode(.inboxStack)
                        }
                    },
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

    // MARK: - Calm Low-Cognitive-Load Control Cluster (Strip · Inbox · Pill + ✨ + 🔔)

    private var controlCluster: some View {
        let btnSize: CGFloat = isSlim ? 19 : (config.density == .editorial ? 24 : 21)

        return HStack(spacing: isSlim ? 4 : 5) {
            // ALWAYS visible: Strip | Inbox | Pill segmented switcher
            hudModeSwitcher(compact: isSlim)

            // ALWAYS visible: Assistente de HUD Voz/Texto + Widgets (✨) & Urgência / Sons / DND (🔔)
            assistantTriggerButton(size: btnSize)
                .fixedSize()
            urgencyTriggerButton(size: btnSize)
                .fixedSize()

            // Stable-geometry pause & hide (fade opacity on hover — NEVER shift Strip|Inbox|Pill under the cursor!)
            HStack(spacing: 3.5) {
                hudIconButton(
                    symbol: isManuallyPaused ? "play.fill" : "pause.fill",
                    size: btnSize,
                    help: isManuallyPaused ? "Retomar ticker" : "Pausar ticker"
                ) {
                    isManuallyPaused.toggle()
                }
                .fixedSize()

                hudIconButton(
                    symbol: "xmark",
                    size: btnSize,
                    help: "Ocultar Ticker HUD (⌥⇧⌘T)"
                ) {
                    onHide()
                }
                .fixedSize()
            }
            .opacity((isHovering || isManuallyPaused) ? 1.0 : 0.42)
            .animation(.easeOut(duration: 0.14), value: isHovering || isManuallyPaused)
            .fixedSize()
        }
        .fixedSize()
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

// MARK: - Prism Orbit Spatial Inbox Subviews (Floating Glass Islands & Hover-Only Chrome)

private struct SpatialCapsuleIconButton: View {
    let symbol: String
    let tint: Color
    let isActive: Bool
    let palette: TickerHUDPalette
    let help: String
    var onHoverTooltip: ((String?) -> Void)? = nil
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isHovered ? palette.primaryText : tint)
                .frame(width: 26, height: 26)
                .background(
                    Circle().fill(
                        isActive
                            ? palette.accent.opacity(0.18)
                            : (isHovered ? palette.hoverSurface : Color.clear)
                    )
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
            onHoverTooltip?(hovering ? help : nil)
        }
    }
}

private struct TickerInboxCardView: View {
    let item: TickerItem
    @Bindable var store: TickerStore
    @Bindable var config: TickerConfigStore
    @Bindable var deckStore: TickerWidgetDeckStore
    let palette: TickerHUDPalette
    let onSelectItem: (TickerItem) -> Void
    let onDismissItem: (UUID) -> Void
    let onInlineReplyActiveChanged: (Bool) -> Void

    @State private var isCardHovered = false
    @State private var inlinePendingAction: TickerCardAction? = nil
    @State private var inlineNoteText = ""
    @State private var inlineFeedback: String? = nil
    @State private var hostWindowBox = TickerHostWindowBox()
    @FocusState private var isInlineNoteFocused: Bool

    private static let warmAmber = Color(red: 0.98, green: 0.72, blue: 0.26)

    var body: some View {
        let isActionable = item.hasPendingInteraction
        let isBreakingAlert = !isActionable && (item.priority == .breaking || item.incidentStatus == .detected)
        let provenanceName = item.interaction?.provenance ?? item.source
        let scale = CGFloat(config.readingScale)
        let clampedTitleScale = min(scale, 1.12)
        let dotColor: Color = {
            if isActionable { return Self.warmAmber }
            if isBreakingAlert { return TickerTheme.breaking }
            if item.priority == .urgent { return TickerTheme.urgent }
            return palette.accent
        }()
        let borderGlow: Color? = {
            if isActionable { return Self.warmAmber.opacity(0.55) }
            if isBreakingAlert { return TickerTheme.breaking.opacity(0.45) }
            return nil
        }()

        VStack(alignment: .leading, spacing: isActionable ? 10 : 6) {
            Button {
                onSelectItem(item)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 5.5, height: 5.5)

                        Text(provenanceName)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.primaryText.opacity(0.92))
                            .lineLimit(1)

                        Text("#\(item.channel)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(palette.tertiaryText)
                            .lineLimit(1)

                        if isActionable {
                            Text("⇄")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(Self.warmAmber)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Self.warmAmber.opacity(0.14)))
                        } else if isBreakingAlert {
                            Text("ALERTA")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(TickerTheme.breaking)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(TickerTheme.breaking.opacity(0.14)))
                        }

                        Spacer(minLength: 4)

                        ZStack(alignment: .trailing) {
                            Text(item.shortAgeLabel)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(palette.tertiaryText)
                                .opacity(isCardHovered ? 0 : 1)

                            HStack(spacing: 2) {
                                hoverGlyphButton(
                                    symbol: "bolt.horizontal.fill",
                                    tint: palette.accent,
                                    help: "Investigar e agir com ⚡ Pi"
                                ) {
                                    openTickerItemInPiQuickChat(item)
                                }

                                hoverGlyphButton(
                                    symbol: "macwindow.badge.plus",
                                    tint: palette.secondaryText,
                                    help: "Destacar canal #\(item.channel) como Widget Flutuante"
                                ) {
                                    let spec = TickerFloatingWidgetSpec.presetChannel(
                                        item.channel,
                                        offsetIndex: deckStore.widgets.count
                                    )
                                    _ = deckStore.upsertWidget(spec)
                                    ToastHUD.shared.show(
                                        title: "Widget #\(item.channel) em órbita",
                                        subtitle: "Arraste livremente na tela",
                                        symbolName: "macwindow.badge.plus",
                                        accent: palette.accent
                                    )
                                }

                                hoverGlyphButton(
                                    symbol: "arrow.up.left.and.arrow.down.right",
                                    tint: palette.secondaryText,
                                    help: "Expandir card completo"
                                ) {
                                    onSelectItem(item)
                                }

                                hoverGlyphButton(
                                    symbol: "xmark",
                                    tint: palette.secondaryText,
                                    help: "Dispensar item"
                                ) {
                                    onDismissItem(item.id)
                                }
                            }
                            .opacity(isCardHovered ? 1 : 0)
                            .allowsHitTesting(isCardHovered)
                        }
                    }

                    Text(TickerAILayerEngine.shared.cleanLayer1Title(for: item))
                        .font(
                            .system(
                                size: (isActionable ? 13.5 : 13) * clampedTitleScale,
                                weight: isActionable ? .semibold : .medium,
                                design: config.fontStyle.fontDesign
                            )
                        )
                        .foregroundStyle(palette.primaryText)
                        .lineSpacing(3)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if let preview = compactPreviewText(for: item) {
                        TickerEditorialText.markdown(preview)
                            .font(.system(size: 11.5 * scale))
                            .foregroundStyle(palette.secondaryText)
                            .lineSpacing(3)
                            .lineLimit(isActionable ? 2 : 1)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Action bar ONLY for pending 2-way interactive cards (at most 2 inline actions + … menu)
            if isActionable, let interaction = item.interaction, !interaction.actions.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(interaction.actions.prefix(2))) { action in
                        actionCapsuleButton(action: action, interaction: interaction)
                    }

                    if interaction.actions.count > 2 {
                        Menu {
                            ForEach(Array(interaction.actions.dropFirst(2))) { extra in
                                Button(extra.label) {
                                    commit(extra, interaction: interaction)
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(palette.secondaryText)
                                .frame(width: 26, height: 26)
                                .background(
                                    Capsule().fill(palette.isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.08))
                                )
                                .overlay(
                                    Capsule().strokeBorder(palette.divider, lineWidth: 0.7)
                                )
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Mais ações")
                    }

                    Spacer(minLength: 0)
                }

                if let pendingAction = inlinePendingAction {
                    HStack(spacing: 6) {
                        TextField(
                            interaction.input?.placeholder ?? "Nota para \"\(pendingAction.label)\"…",
                            text: $inlineNoteText
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5 * clampedTitleScale))
                        .foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(palette.isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.08))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Self.warmAmber.opacity(0.55), lineWidth: 0.9)
                        )
                        .focused($isInlineNoteFocused)
                        .onSubmit {
                            submitInlineReply(interaction: interaction)
                        }

                        Button {
                            submitInlineReply(interaction: interaction)
                        } label: {
                            Text("Enviar")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(palette.isLight ? .white : Color(white: 0.08))
                                .padding(.horizontal, 9)
                                .frame(height: 25)
                                .background(
                                    Capsule().fill(palette.isLight ? Color(white: 0.12) : Color.white.opacity(0.92))
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(inlineNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(inlineNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1.0)

                        Button {
                            cancelInlineReply()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(palette.secondaryText)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(palette.subtleSurface))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Cancelar resposta rápida")
                    }
                    .padding(.top, 2)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            if let inlineFeedback {
                let isError = inlineFeedback.hasPrefix("⚠")
                HStack(spacing: 5) {
                    Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isError ? MiniBoxTheme.signalRed : MiniBoxTheme.signalGreen)
                    Text(inlineFeedback)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isError ? MiniBoxTheme.signalRed : MiniBoxTheme.signalGreen)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, isActionable ? 13 : 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TickerHostWindowBinder(box: hostWindowBox))
        .modifier(
            TickerGlassIsland(
                cornerRadius: isActionable ? 15 : 14,
                isLight: palette.isLight,
                accent: palette.accent,
                nsAppearance: palette.nsAppearance,
                borderGlow: borderGlow,
                isElevated: isActionable
            )
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isCardHovered = hovering
            }
        }
        .onDisappear {
            if inlinePendingAction != nil {
                onInlineReplyActiveChanged(false)
            }
        }
    }

    private func hoverGlyphButton(
        symbol: String,
        tint: Color,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func actionCapsuleButton(action: TickerCardAction, interaction: TickerInteractionState) -> some View {
        let fg: Color = {
            switch action.style {
            case .primary: return palette.isLight ? .white : Color(white: 0.08)
            case .secondary: return palette.primaryText
            case .destructive: return TickerTheme.breaking
            }
        }()
        let bg: Color = {
            switch action.style {
            case .primary: return palette.isLight ? Color(white: 0.12) : Color.white.opacity(0.92)
            case .secondary: return palette.isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.08)
            case .destructive: return TickerTheme.breaking.opacity(0.14)
            }
        }()
        let stroke: Color = {
            switch action.style {
            case .primary: return Color.clear
            case .secondary: return palette.isLight ? Color.black.opacity(0.11) : Color.white.opacity(0.14)
            case .destructive: return TickerTheme.breaking.opacity(0.32)
            }
        }()

        return Button {
            commit(action, interaction: interaction)
        } label: {
            HStack(spacing: 4.5) {
                if let symbol = action.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 9.5, weight: .semibold))
                } else if action.requiresInput {
                    Image(systemName: "pencil")
                        .font(.system(size: 9, weight: .semibold))
                }
                Text(action.label)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(fg)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(Capsule().fill(bg))
            .overlay(Capsule().strokeBorder(stroke, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    private func commit(_ action: TickerCardAction, interaction: TickerInteractionState) {
        if action.requiresInput {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                inlinePendingAction = action
                inlineNoteText = ""
            }
            onInlineReplyActiveChanged(true)
            hostWindowBox.window?.makeKeyAndOrderFront(nil)
            isInlineNoteFocused = true
            DispatchQueue.main.async {
                hostWindowBox.window?.makeKeyAndOrderFront(nil)
                isInlineNoteFocused = true
            }
            return
        }

        let isLive = TickerResponseBroker.shared.hasLiveListener(for: interaction)
        let result = TickerResponseBroker.shared.commitResponse(
            interactionID: interaction.interactionID,
            actionID: action.id,
            store: store
        )
        switch result {
        case .committed(let resp):
            withAnimation(.easeOut(duration: 0.16)) {
                inlineFeedback = isLive ? "✓ Salvo · enviando · \(resp.actionLabel)" : "✓ Salvo · aguardando agente · \(resp.actionLabel)"
                inlinePendingAction = nil
                inlineNoteText = ""
            }
            onInlineReplyActiveChanged(false)
            ToastHUD.shared.show(
                title: isLive
                    ? "✓ Salvo · enviando para \(interaction.provenance) · \(resp.actionLabel)"
                    : "✓ Salvo · aguardando \(interaction.provenance) buscar · \(resp.actionLabel)",
                subtitle: item.text,
                symbolName: isLive ? "paperplane.circle.fill" : "checkmark.circle.fill",
                accent: isLive ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber
            )
        case .persistenceFailed(let reason):
            withAnimation(.easeOut(duration: 0.16)) {
                inlineFeedback = "⚠ Erro ao salvar"
            }
            ToastHUD.shared.show(
                title: "Erro ao salvar resposta",
                subtitle: reason,
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalRed
            )
        default:
            break
        }
    }

    private func submitInlineReply(interaction: TickerInteractionState) {
        guard let pendingAction = inlinePendingAction else { return }
        let note = inlineNoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return }
        let isLive = TickerResponseBroker.shared.hasLiveListener(for: interaction)
        let result = TickerResponseBroker.shared.commitResponse(
            interactionID: interaction.interactionID,
            actionID: pendingAction.id,
            inputText: note,
            store: store
        )
        switch result {
        case .committed(let resp):
            withAnimation(.easeOut(duration: 0.16)) {
                inlineFeedback = isLive ? "✓ Salvo · enviando · \(resp.actionLabel)" : "✓ Salvo · aguardando agente · \(resp.actionLabel)"
                inlinePendingAction = nil
                inlineNoteText = ""
            }
            isInlineNoteFocused = false
            onInlineReplyActiveChanged(false)
            ToastHUD.shared.show(
                title: isLive
                    ? "✓ Salvo · enviando para \(interaction.provenance) · \(resp.actionLabel)"
                    : "✓ Salvo · aguardando \(interaction.provenance) buscar · \(resp.actionLabel)",
                subtitle: note,
                symbolName: isLive ? "paperplane.circle.fill" : "checkmark.circle.fill",
                accent: isLive ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber
            )
        case .persistenceFailed(let reason):
            withAnimation(.easeOut(duration: 0.16)) {
                inlineFeedback = "⚠ Erro ao salvar"
            }
            ToastHUD.shared.show(
                title: "Erro ao salvar resposta",
                subtitle: reason,
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalRed
            )
        default:
            break
        }
    }

    private func cancelInlineReply() {
        withAnimation(.easeOut(duration: 0.16)) {
            inlinePendingAction = nil
            inlineNoteText = ""
        }
        isInlineNoteFocused = false
        onInlineReplyActiveChanged(false)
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
}

private struct SpatialNoiseRowView: View {
    let item: TickerItem
    let palette: TickerHUDPalette
    let onSelect: () -> Void
    let onDismiss: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onSelect) {
                HStack(spacing: 6) {
                    Text(item.interaction?.provenance ?? item.source)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                        .fixedSize()

                    Text("·")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.tertiaryText)

                    Text(item.text)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(palette.primaryText.opacity(0.90))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isHovered {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryText)
                        .frame(width: 18, height: 18)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Dispensar")
            } else {
                Text(item.shortAgeLabel)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(palette.tertiaryText)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(isHovered ? palette.subtleSurface : Color.clear)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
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
    let onOpenInbox: () -> Void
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

                    // Vivid ⚡ AÇÃO badge for pending interactive 2-way AI cards
                    if item.hasPendingInteraction {
                        HStack(spacing: 3.5) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 8, weight: .bold))
                            Text("AÇÃO")
                                .font(.system(size: 8.5, weight: .black, design: .monospaced))
                                .tracking(0.55)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(MiniBoxTheme.vermilion)
                                .shadow(color: MiniBoxTheme.vermilion.opacity(0.70), radius: 4)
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

                    // Headline Typography (Layer 0 humanized — zero cryptic IDs!)
                    Text(TickerAILayerEngine.shared.cleanLayer1Title(for: item))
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
            if item.hasPendingInteraction {
                Button("Abrir no AI Inbox Stack") {
                    onOpenInbox()
                }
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
    /// Default card width — the resizable floating panel adapts smoothly when dragged wider/taller.
    static let defaultCardWidth: CGFloat = 580
    private static let horizontalPadding: CGFloat = 20
    private static let warmAmber = Color(red: 0.98, green: 0.72, blue: 0.26)

    let itemID: UUID
    let fallbackItem: TickerItem
    @Bindable var store: TickerStore
    @Bindable var config: TickerConfigStore
    let onDismissItem: (UUID) -> Void
    let onOpenMissionControl: () -> Void
    let onActionCommitted: (TickerCardAction, TickerUserResponse) -> Void
    let onRemeasure: () -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var systemColorScheme
    @State private var isCloseHovered = false
    @State private var isLinkHovered = false
    @State private var isSendHovered = false
    @State private var isHeaderHovered = false
    @State private var showInlinePrism = false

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
        let isActionable = item.hasPendingInteraction

        VStack(alignment: .leading, spacing: 0) {
            header(for: item)
                .padding(.horizontal, Self.horizontalPadding)
                .padding(.top, 14)
                .padding(.bottom, 11)
                .background(TickerHeaderDragArea())
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHeaderHovered = hovering
                    }
                }

            Rectangle()
                .fill(palette.divider.opacity(0.75))
                .frame(height: 0.65)

            // Scrolls only when the card is capped by the screen height; otherwise hugs content cleanly.
            ScrollView(.vertical) {
                content(for: item)
                    .padding(.horizontal, Self.horizontalPadding)
                    .padding(.top, 14)
                    .padding(.bottom, 18)
            }
            .scrollBounceBehavior(.basedOnSize)

            Rectangle()
                .fill(palette.divider)
                .frame(height: 0.75)

            actionBar(for: item)
                .padding(.horizontal, Self.horizontalPadding)
                .padding(.vertical, 12)
                .background(palette.subtleSurface.opacity(0.45))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(
            TickerGlassIsland(
                cornerRadius: 16,
                isLight: palette.isLight,
                accent: palette.accent,
                nsAppearance: palette.nsAppearance,
                customOpacity: palette.isLight ? 0.90 : 0.80,
                borderGlow: isActionable ? Self.warmAmber.opacity(0.55) : nil,
                isElevated: true,
                includeShadow: false
            )
        )
        .overlay(alignment: .bottomTrailing) {
            ZStack(alignment: .bottomTrailing) {
                TickerSurfaceResizeHandle(
                    handle: .bottomTrailing,
                    spec: TickerHUDViewSpec(
                        mode: .inboxStack,
                        minSize: NSSize(width: 440, height: 380),
                        maxSize: NSSize(width: 960, height: 860),
                        defaultSize: NSSize(width: 560, height: 500),
                        allowsHorizontalResize: true,
                        allowsVerticalResize: true,
                        isSpatialIslandSurface: true,
                        allowsSmartPanelDrag: false
                    ),
                    onBegin: {},
                    onEnd: { finalFrame in
                        config.saveDetailSize(finalFrame.size)
                    }
                )
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(palette.tertiaryText.opacity(0.55))
                    .padding(5)
                    .allowsHitTesting(false)
            }
            .frame(width: 22, height: 22)
        }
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

    // MARK: Header — grip · source · #channel · status … scale · timestamp ×

    private func header(for item: TickerItem) -> some View {
        let dotColor: Color = item.hasPendingInteraction
            ? Self.warmAmber
            : (item.priority != .normal ? palette.sourceTint(for: item) : palette.accent)

        return HStack(alignment: .center, spacing: 7) {
            DragGripDots(color: palette.tertiaryText.opacity(isHeaderHovered ? 0.85 : 0.42))
                .frame(width: 9, height: 12)
                .allowsHitTesting(false)

            Circle()
                .fill(dotColor)
                .frame(width: 6.5, height: 6.5)
                .shadow(color: dotColor.opacity(0.55), radius: 2.5)
                .allowsHitTesting(false)

            Text(item.interaction?.provenance ?? item.source)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .allowsHitTesting(false)

            Text("#\(item.channel)")
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.secondaryText)
                .lineLimit(1)
                .allowsHitTesting(false)

            if item.hasPendingInteraction {
                headerBadge(
                    text: "⇄ AÇÃO",
                    symbol: nil,
                    color: Self.warmAmber
                )
                .allowsHitTesting(false)
            } else if let status = item.incidentStatus {
                headerBadge(
                    text: status.label,
                    symbol: status.symbolName,
                    color: status.color
                )
                .allowsHitTesting(false)
            } else if let priorityLabel = item.priority.badgeLabel {
                headerBadge(
                    text: priorityLabel,
                    symbol: nil,
                    color: palette.sourceTint(for: item)
                )
                .allowsHitTesting(false)
            }

            Spacer(minLength: 10)

            HStack(spacing: 3) {
                Button {
                    config.readingScale = max(0.85, config.readingScale - 0.05)
                } label: {
                    Text("A−")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 24, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5.5).fill(palette.subtleSurface))
                }
                .buttonStyle(.plain)
                .help("Diminuir escala de leitura (\(Int((config.readingScale * 100).rounded()))%)")

                Text("\(Int((config.readingScale * 100).rounded()))%")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.tertiaryText)
                    .frame(minWidth: 32)
                    .allowsHitTesting(false)

                Button {
                    config.readingScale = min(1.35, config.readingScale + 0.05)
                } label: {
                    Text("A+")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 24, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5.5).fill(palette.subtleSurface))
                }
                .buttonStyle(.plain)
                .help("Aumentar escala de leitura (\(Int((config.readingScale * 100).rounded()))%)")
            }

            Text(formattedTimestamp(item.updatedAt))
                .font(.system(size: 11, weight: .regular))
                .monospacedDigit()
                .foregroundStyle(palette.tertiaryText)
                .lineLimit(1)
                .fixedSize()
                .allowsHitTesting(false)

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
        let scale = CGFloat(config.readingScale)
        let titleScale = min(scale, 1.15)
        let layer1Title = TickerAILayerEngine.shared.cleanLayer1Title(for: item)
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(layer1Title)
                    .font(.system(size: 15 * titleScale, weight: .semibold, design: config.fontStyle.fontDesign))
                    .foregroundStyle(palette.primaryText)
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)

                if layer1Title != item.text {
                    Text(item.text)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(palette.tertiaryText)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
            }

            // Layer 2: Dynamic Generative UI Blueprint (cached on disk + Enxuto/Completo + Inline Co-Pilot)
            TickerGenerativeDetailView(
                item: item,
                style: palette.visualStyle,
                accent: palette.accent,
                onHeightChanged: onRemeasure
            )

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

            if showInlinePrism {
                TickerInlinePrismPanel(
                    item: item,
                    style: palette.visualStyle,
                    onHeightChanged: {
                        onRemeasure()
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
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
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let scale = CGFloat(config.readingScale)
        return TickerEditorialText.markdown(details)
            .font(.system(size: 13 * scale, weight: .regular, design: config.fontStyle.fontDesign))
            .foregroundStyle(palette.primaryText.opacity(0.90))
            .lineSpacing(4.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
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
            Button {
                openTickerItemInPiQuickChat(item)
                onClose()
            } label: {
                pillLabel("Pi", symbol: "bolt.horizontal.fill")
            }
            .buttonStyle(InspectPillButtonStyle(kind: .primary, palette: palette))
            .help("Investigar e agir neste item com o Quick Chat (⚡ Pi)")

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    showInlinePrism.toggle()
                }
                onRemeasure()
            } label: {
                pillLabel(showInlinePrism ? "Ocultar Prism" : "Prism Rápido", symbol: "diamond.fill")
            }
            .buttonStyle(InspectPillButtonStyle(kind: .secondary, palette: palette))
            .help("Consultar Prism Rápido inline sobre este card")

            Button {
                onOpenMissionControl()
            } label: {
                pillLabel("Mission Control", symbol: "shield.lefthalf.filled")
            }
            .buttonStyle(InspectPillButtonStyle(kind: .secondary, palette: palette))
            .help("Abrir este card no Mission Control + Prism")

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
            if handoff.canOpenInPrism {
                Button {
                    sendToPrism(item)
                } label: {
                    Label("Abrir no Prism Completo", systemImage: "diamond.fill")
                }
            }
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

// MARK: - Active Co-Pilot 1-Click Pi Quick Chat Handoff

@MainActor
internal func openTickerItemInPiQuickChat(_ item: TickerItem) {
    // Security (P1): Never scrape untrusted paths from card text to pick a CLI working directory;
    // Prism pre-fills the prompt for explicit user review before running any filesystem/shell tools.
    let opened = MiniBoxHandoff.shared.openQuickChatWithContext(
        prompt: item.quickChatInvestigationPrompt(),
        title: item.text,
        workspacePath: nil
    )
    if !opened {
        ToastHUD.shared.show(
            title: "Quick Chat (⚡ Pi) indisponível",
            subtitle: "Ative o Prism / Quick Chat nas configurações do MiniBox",
            symbolName: "bolt.horizontal.fill",
            accent: TickerTheme.urgent
        )
    }
}

/// Scans `item.details`, `item.text`, and structured card blocks for an existing local directory
/// (or file path whose parent directory exists) so `⚡ Pi` attaches straight to the right repo/folder.
private func extractLocalWorkspaceDirectory(from item: TickerItem) -> String? {
    var candidatesText: [String] = []
    if let details = item.details, !details.isEmpty {
        candidatesText.append(details)
    }
    candidatesText.append(item.text)
    if let blocks = item.interaction?.blocks {
        for block in blocks {
            switch block {
            case .callout(_, _, let title, let body):
                if let title { candidatesText.append(title) }
                candidatesText.append(body)
            case .keyValue(_, let title, let rows):
                if let title { candidatesText.append(title) }
                for row in rows {
                    candidatesText.append(row.value)
                }
            case .codeDiff(_, let title, _, let snippet):
                if let title { candidatesText.append(title) }
                candidatesText.append(String(snippet.prefix(400)))
            case .progress(_, let label, _, let detail):
                candidatesText.append(label)
                if let detail { candidatesText.append(detail) }
            case .checklist, .choiceGroup, .textInput:
                break
            }
        }
    }

    let combined = candidatesText.joined(separator: "\n")
    guard let regex = try? NSRegularExpression(
        pattern: #"(?:~|/(?:Users|Volumes|opt|tmp|var|Applications))/[A-Za-z0-9._/\-+]+"#,
        options: []
    ) else {
        return nil
    }

    let nsRange = NSRange(combined.startIndex..<combined.endIndex, in: combined)
    let matches = regex.matches(in: combined, options: [], range: nsRange)
    let fm = FileManager.default

    for match in matches {
        guard let range = Range(match.range, in: combined) else { continue }
        var rawPath = String(combined[range])
        while let last = rawPath.last, ".,;:!?)]}\"'`".contains(last) {
            rawPath.removeLast()
        }
        guard !rawPath.isEmpty else { continue }
        let expanded = (rawPath as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDir) {
            if isDir.boolValue {
                return url.path
            }
            let parent = url.deletingLastPathComponent()
            var parentIsDir: ObjCBool = false
            if fm.fileExists(atPath: parent.path, isDirectory: &parentIsDir), parentIsDir.boolValue {
                return parent.path
            }
        }
    }
    return nil
}

// MARK: - Drag Grip Visual & Native Window Drag / Resize Helpers

internal struct DragGripDots: View {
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

/// Captures the hosting `NSWindow` weakly so non-activating floating panels can focus inline inputs
/// via `makeKeyAndOrderFront(nil)` without calling `NSApp.activate` or switching macOS Spaces.
@MainActor
internal final class TickerHostWindowBox {
    weak var window: NSWindow?
}

internal struct TickerHostWindowBinder: NSViewRepresentable {
    let box: TickerHostWindowBox

    func makeNSView(context: Context) -> TickerHostWindowTrackingNSView {
        let view = TickerHostWindowTrackingNSView()
        view.box = box
        return view
    }

    func updateNSView(_ nsView: TickerHostWindowTrackingNSView, context: Context) {
        nsView.box = box
        if let window = nsView.window {
            box.window = window
        }
    }
}

internal final class TickerHostWindowTrackingNSView: NSView {
    weak var box: TickerHostWindowBox?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        box?.window = window
    }
}

/// Reusable transparent native AppKit drag surface for all TickerTool floating headers.
/// Uses non-blocking `mouseDown` / `mouseDragged` / `mouseUp` responder tracking so dragging
/// works 100% reliably on `.nonactivatingPanel` AND regular `NSPanel` at 120Hz with zero freeze.
internal struct TickerHeaderDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> TickerHeaderDragNSView {
        TickerHeaderDragNSView()
    }

    func updateNSView(_ nsView: TickerHeaderDragNSView, context: Context) {}
}

internal final class TickerHeaderDragNSView: NSView {
    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint?
    private var didMove = false
    private var pushedClosedHand = false

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else {
            super.mouseDown(with: event)
            return
        }
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = window.frame.origin
        didMove = false
        if !pushedClosedHand {
            NSCursor.closedHand.push()
            pushedClosedHand = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window,
              let startMouse = dragStartMouse,
              let startOrigin = dragStartOrigin else {
            super.mouseDragged(with: event)
            return
        }
        let currentMouse = NSEvent.mouseLocation
        let dx = currentMouse.x - startMouse.x
        let dy = currentMouse.y - startMouse.y
        if !didMove {
            guard hypot(dx, dy) >= 2.0 else { return }
            didMove = true
            window.delegate?.windowWillMove?(Notification(name: NSWindow.willMoveNotification, object: window))
        }
        window.setFrameOrigin(NSPoint(x: round(startOrigin.x + dx), y: round(startOrigin.y + dy)))
    }

    override func mouseUp(with event: NSEvent) {
        let moved = didMove
        let targetWindow = window
        endDragSession()
        if moved, let targetWindow {
            targetWindow.delegate?.windowDidMove?(Notification(name: NSWindow.didMoveNotification, object: targetWindow))
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            endDragSession()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    private func endDragSession() {
        if pushedClosedHand {
            NSCursor.pop()
            pushedClosedHand = false
        }
        dragStartMouse = nil
        dragStartOrigin = nil
        didMove = false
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

struct VisualEffectBackdrop: NSViewRepresentable {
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
