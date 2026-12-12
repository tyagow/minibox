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

    /// Legacy mode descriptions for command and MCP clients.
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

    private var preferredMode: TickerHUDViewMode
    fileprivate var temporaryMode: TickerHUDViewMode?
    public var viewMode: TickerHUDViewMode {
        get { temporaryMode ?? preferredMode }
        set {
            temporaryMode = nil
            preferredMode = newValue
            defaults.set(newValue.rawValue, forKey: Self.viewModeKey)
        }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.preferredMode = defaults.string(forKey: Self.viewModeKey)
            .flatMap(TickerHUDViewMode.init(rawValue:)) ?? .strip
    }

    public func cycleMode() {
        viewMode = viewMode.next
    }
}

public enum TickerSurfacePreset: String, CaseIterable, Identifiable, Sendable {
    case pill, strip, inbox, split

    public var id: String { rawValue }
    var title: String {
        switch self {
        case .pill: "Pílula"
        case .strip: "Barra"
        case .inbox: "Inbox"
        case .split: "Split"
        }
    }
    var symbol: String {
        switch self {
        case .pill: "capsule"
        case .strip: "rectangle.compress.vertical"
        case .inbox: "rectangle.stack"
        case .split: "rectangle.split.2x1"
        }
    }
    var mode: TickerHUDViewMode {
        switch self {
        case .pill: .calmPill
        case .strip: .strip
        case .inbox: .inboxStack
        case .split: .focus
        }
    }

    func size(in visible: NSRect) -> NSSize {
        switch self {
        case .pill: .init(width: 380, height: 54)
        case .strip: .init(width: min(920, visible.width * 0.68), height: 56)
        case .inbox: .init(width: 460, height: 560)
        case .split: .init(width: 900, height: 640)
        }
    }
}

// MARK: - HUD Controller

@MainActor
@Observable
public final class TickerHUDRuntimeState {
    public static let shared = TickerHUDRuntimeState()

    public var isVoiceListening: Bool = false

    public init() {}
}

@MainActor @Observable
public final class TickerHUDController: NSObject, NSWindowDelegate {
    let store: TickerStore
    let config: TickerConfigStore
    let modeStore: TickerHUDModeStore
    let deckStore: TickerWidgetDeckStore
    let bus: MiniBoxUnifiedSurfaceBus
    let state: MiniBoxSurfaceState
    let voice = TickerVoiceInputController(onDeviceOnly: true)
    let decisionVoice = TickerVoiceInputController(onDeviceOnly: true)
    var selectionGeneration: UInt64 = 0

    public func canApplyCommand(_ generation: UInt64) -> Bool {
        generation == selectionGeneration && !state.isUserEditing
    }
    let reads: TickerReadDiffEngine
    var command = ""
    var commandOpen = false
    var frozenItems: [TickerItem]?
    var incomingDecisionID: UUID?
    var detailChanges: [TickerReadDiffEngine.Change] = []
    var showingOutside = false
    private var lastArchiveIDs: Set<UUID> = []
    private var archivedSelection: UUID?
    private(set) var archiveNoticeCount = 0
    @ObservationIgnored private var archiveNoticeTask: Task<Void, Never>?
    public var routeCommand: ((String, TickerItem?, UInt64) async -> Void)?
    private var hudPanel: TickerHUDPanel?
    private var quickPostPanel: TickerQuickPostPanel?
    private var expiryTimer: Timer?
    private var lastVisibleHUDMode: TickerHUDViewMode = .inboxStack
    private var explicitPill = false
    private var appliedMode: TickerHUDViewMode?
    private var baseline: MiniBoxSurfaceRule?
    private var appliedRule: MiniBoxSurfaceRule?
    private var appliedProfileBundleID: String?
    @ObservationIgnored var deferredProfile: (() -> Void)?
    private var frameBeforeGesture: NSRect?
    private var frameBeforeTemporaryExpand: NSRect?
    private var temporaryFrame: NSRect?
    private var frameBeforeMaximize: NSRect?
    public var isMaximized: Bool { frameBeforeMaximize != nil }
    private var savedFrame: NSRect?
    private let defaults: UserDefaults
    private var appliedPosition: TickerPosition?
    private var appliedFraction: Double?
    private var appliedDensity: TickerDensity?
    private static let frameKey = "minibox.ticker.surfaceFrame"

    static let spec = TickerHUDViewSpec(mode: .inboxStack, minSize: .init(width: 360, height: 48),
        maxSize: .init(width: 4000, height: 2400), defaultSize: .init(width: 432, height: 540),
        allowsHorizontalResize: true, allowsVerticalResize: true, isSpatialIslandSurface: true,
        allowsSmartPanelDrag: false)

    public init(store: TickerStore, config: TickerConfigStore, modeStore: TickerHUDModeStore = .shared,
                deckStore: TickerWidgetDeckStore = .shared, runtimeState: TickerHUDRuntimeState = .shared,
                bus: MiniBoxUnifiedSurfaceBus = .shared, state: MiniBoxSurfaceState? = nil,
                defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        self.reads = store.reads ?? TickerReadDiffEngine(defaults: defaults)
        store.reads = reads
        self.config = config
        self.modeStore = modeStore
        self.deckStore = deckStore
        self.bus = bus
        self.state = state ?? bus.state
        super.init()
        if modeStore.viewMode != .calmPill { lastVisibleHUDMode = modeStore.viewMode }
        if let value = defaults.string(forKey: Self.frameKey) {
            savedFrame = NSRectFromString(value)
        }
        voice.onTranscript = { [weak self] text, _ in self?.command = text }
        deckStore.onDeckChanged = { [weak self] in self?.migrateDeck() }
    }

    func migrateDeck() { state.mergeDeck(deckStore.widgets.map(\.savedView)) }

    // Follow the same pending-first clusters the user sees, including a frozen detail queue.
    private var queueOrder: [UUID] {
        TickerAILayerEngine.shared.buildSemanticClusters(for: frozenItems ?? visibleItems).flatMap(\.itemIDs)
    }

    func moveSelection(by step: Int) {
        let ids = queueOrder
        let index = ids.firstIndex { $0 == state.selectedItemID }.map { $0 + step } ?? (step > 0 ? 0 : ids.count - 1)
        guard ids.indices.contains(index), let item = store.activeItems.first(where: { $0.id == ids[index] }) else { return }
        open(item, keeping: ids)
    }

    private func open(_ item: TickerItem, keeping order: [UUID]) {
        open(item)
        // Marking a decision viewed updates its timestamp. Keep J/K moving forward.
        let position = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        frozenItems?.sort { position[$0.id, default: .max] < position[$1.id, default: .max] }
    }

    func archiveItem(_ item: TickerItem) {
        let order = queueOrder
        guard let archived = store.archive(id: item.id) else { return }
        didArchive([archived], order: order)
    }

    func archiveCompleted(group: [UUID]? = nil) {
        let order = queueOrder
        let batch = group.map { store.archiveGroup(Set($0)) } ?? store.archiveCompletedAndRead()
        didArchive(batch, order: order)
    }

    private func didArchive(_ batch: [TickerItem], order: [UUID]) {
        guard !batch.isEmpty else { return }
        let ids = Set(batch.map(\.id))
        lastArchiveIDs = ids
        archivedSelection = state.selectedItemID.flatMap { ids.contains($0) ? $0 : nil }
        frozenItems?.removeAll { ids.contains($0.id) }
        if let incomingDecisionID, ids.contains(incomingDecisionID) { self.incomingDecisionID = nil }
        archiveNoticeCount = batch.count
        archiveNoticeTask?.cancel()
        archiveNoticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.archiveNoticeCount = 0
        }
        guard let archivedSelection, let index = order.firstIndex(of: archivedSelection) else { return }
        let current = visibleItems
        let remaining = Set(current.map(\.id))
        let next = order.dropFirst(index + 1).first(where: remaining.contains)
            ?? order.prefix(index).last(where: remaining.contains)
        if let item = current.first(where: { $0.id == next }) ?? current.first { open(item, keeping: order) }
        else { closeDetail() }
    }

    @discardableResult
    func restoreArchive(_ ids: Set<UUID>) -> Bool {
        guard store.restoreArchived(ids: ids) else { return false }
        lastArchiveIDs.subtract(ids)
        archiveNoticeCount = min(archiveNoticeCount, lastArchiveIDs.count)
        if let archivedSelection, ids.contains(archivedSelection),
           let restored = store.activeItems.first(where: { $0.id == archivedSelection }) {
            self.archivedSelection = nil
            open(restored)
        } else if frozenItems != nil {
            frozenItems?.append(contentsOf: visibleItems.filter { ids.contains($0.id) })
        }
        return true
    }

    @discardableResult
    func undoArchive() -> Bool {
        restoreArchive(lastArchiveIDs)
    }

    public var isVisible: Bool { hudPanel?.isVisible == true }
    // Legacy callers use this to promote an implicit compact launch on explicit toggle.
    public var isDelegatedToLivingCapsule: Bool {
        if let savedFrame, savedFrame.height <= 68 && savedFrame.width <= 400 { return false }
        return modeStore.viewMode == .calmPill && !explicitPill && !isVisible &&
            MiniBoxAppContextStore.shared.universalWidgetEnabled
    }

    public func toggleHUD() {
        if isVisible { hideHUD() }
        else {
            if isDelegatedToLivingCapsule { modeStore.viewMode = lastVisibleHUDMode }
            showHUD(userInitiated: true)
        }
    }

    public func selectViewMode(_ mode: TickerHUDViewMode, userInitiated: Bool = true) {
        frameBeforeTemporaryExpand = nil
        temporaryFrame = nil
        frameBeforeMaximize = nil
        modeStore.viewMode = mode
        explicitPill = userInitiated && mode == .calmPill
        if mode != .calmPill { lastVisibleHUDMode = mode }
        appliedMode = nil
        if userInitiated && !isVisible { showHUD(userInitiated: true) }
        else { refreshLayout() }
    }

    private var visibleFrame: NSRect {
        (NSApp == nil ? nil : activeScreen()?.visibleFrame) ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func presetFrame(_ preset: TickerSurfacePreset) -> NSRect {
        let visible = visibleFrame
        let anchor = hudPanel?.frame ?? appliedRule?.frame ?? savedFrame ?? defaultFrame()
        var size = preset.size(in: visible)
        let textScale = max(1.0, config.displayScale.metrics(.ticker).text)
        if textScale > 1.05 && (preset == .inbox || preset == .split) {
            let boost = min(1.38, 1.0 + (textScale - 1.0) * 0.85)
            let maxBounds = visible.insetBy(dx: 24, dy: 24)
            size.width = min(maxBounds.width, (size.width * boost).rounded())
            size.height = min(maxBounds.height, (size.height * boost).rounded())
        }
        let target = NSRect(x: anchor.midX - size.width / 2, y: anchor.maxY - size.height,
                            width: size.width, height: size.height)
        return TickerSurfaceGeometry.clampFrame(target, spec: Self.spec, in: visible)
    }

    public func toggleMaximize() {
        let target: NSRect
        if let restored = frameBeforeMaximize {
            frameBeforeMaximize = nil
            target = clamped(restored)
            modeStore.temporaryMode = temporaryFrame.map { $0.width >= 640 ? .focus : .inboxStack }
        } else {
            frameBeforeMaximize = currentFrame
            target = clamped(visibleFrame.insetBy(dx: 28, dy: 28))
            modeStore.temporaryMode = .focus
        }
        rememberLayout()
        presentFloating(target, animate: true)
    }

    public func applySurfacePreset(_ preset: TickerSurfacePreset, userInitiated: Bool = true) {
        guard userInitiated || !bus.isPrismTickerVisible else { return }
        let frame = presetFrame(preset)
        frameBeforeTemporaryExpand = nil
        temporaryFrame = nil
        frameBeforeMaximize = nil
        modeStore.viewMode = preset.mode
        explicitPill = preset == .pill && userInitiated
        if preset != .pill { lastVisibleHUDMode = preset.mode }
        saveFrame(frame)
        rememberLayout()
        presentFloating(frame, animate: userInitiated)
    }

    public func showHUDForIncomingDecision(_ item: TickerItem? = nil, userInitiated: Bool = false) {
        if !userInitiated && bus.isPrismTickerVisible {
            if let item {
                if frozenItems != nil && state.selectedItemID != item.id { incomingDecisionID = item.id }
                ToastHUD.shared.show(title: "Nova decisão 2-Way · \(item.source)", symbolName: "bolt.fill", accent: .orange)
            }
            return
        }
        if userInitiated && commandOpen { closeCommand() }
        expandTemporarily(waking: true)
        guard let item else { return }
        if !userInitiated && hasUnsavedUserDraft {
            if state.selectedItemID != item.id { incomingDecisionID = item.id }
            return
        }
        open(item)
    }

    public func showHUD(userInitiated: Bool = false) {
        if userInitiated {
            presentFloating(clamped(savedFrame ?? presetFrame(.inbox)))
            return
        }
        guard !state.isUserEditing else { return }
        if bus.bridge != nil && bus.isPrismAvailable && !bus.detached {
            if NSApp == nil || bus.isPrismTickerVisible { config.isHUDVisible = false }
            else { showHUDForIncomingDecision() }
            return
        }
        if hudPanel == nil { presentFloating(clamped(appliedRule?.frame ?? savedFrame ?? defaultFrame())) }
    }

    private func presentFloating(_ frame: NSRect, animate: Bool = false, autoWake: Bool = false) {
        // The controller is already presenting the panel. Avoid a second show via setDetached.
        if !bus.detached && bus.bridge != nil && bus.isPrismAvailable {
            if autoWake { bus.detachForAutoWake() }
            else { bus.detach(reveal: false) }
        }
        config.isHUDVisible = true
        guard NSApp != nil else { return }
        if let panel = hudPanel {
            if panel.frame != frame { panel.setFrame(frame, display: true, animate: animate) }
            panel.orderFrontRegardless()
            return
        }
        store.pruneExpired()
        startExpiryTimer()
        rememberLayout()
        let panel = TickerHUDPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.delegate = self
        hudPanel = panel
        let host = NSHostingView(rootView: TickerSurfaceView(controller: self, floating: true))
        host.sizingOptions = []
        panel.contentView = host
        MiniBoxWindowDragInstaller.install(on: panel, policy: .init(
            onBegin: { [weak self] in self?.beginGesture() },
            onEnd: { [weak self] window in self?.finishGesture(window.frame) }
        ))
        panel.orderFrontRegardless()
    }

    public func hideHUD(preservingEditing: Bool = false) {
        config.isHUDVisible = false
        explicitPill = false
        stopExpiryTimer()
        if let panel = hudPanel {
            hudPanel = nil
            bus.notifySurfaceHidden(window: panel)
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
        }
        frameBeforeMaximize = nil
        modeStore.temporaryMode = nil
        restoreTemporaryFrame()
        bus.restoreDockedModeIfNeeded()
        if preservingEditing {
            voice.stopListening(commitFinal: false)
            decisionVoice.stopListening(commitFinal: false)
        } else {
            endEditing()
        }
    }

    public func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSWindow, panel === hudPanel else { return }
        hudPanel = nil
        hideHUD()
    }

    func endEditing() {
        selectionGeneration += 1
        commandOpen = false
        voice.stopListening(commitFinal: false)
        decisionVoice.stopListening(commitFinal: false)
        if state.selectedItemID == nil { frozenItems = nil }
        finishEditing()
    }

    private func defaultFrame() -> NSRect {
        let visible = visibleFrame
        var size = TickerHUDViewSpec.spec(for: modeStore.viewMode).defaultSize
        if modeStore.viewMode == .strip {
            size.width = visible.width * config.floatingWidthFraction
            size.height = config.density.barHeight + 20
        }
        size.height = max(48, size.height)
        let y = config.position == .bottom ? visible.minY + 12 : visible.maxY - size.height - 12
        return NSRect(x: visible.midX - size.width / 2, y: y,
                      width: size.width, height: size.height)
    }

    private func clamped(_ frame: NSRect) -> NSRect {
        guard NSApp != nil else { return TickerSurfaceGeometry.clampFrame(frame, spec: Self.spec, in: visibleFrame) }
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) } ?? activeScreen()
        guard let visible = screen?.visibleFrame else { return frame }
        return TickerSurfaceGeometry.clampFrame(frame, spec: Self.spec, in: visible)
    }

    private func rememberLayout() {
        appliedMode = modeStore.viewMode
        appliedPosition = config.position
        appliedDensity = config.density
        appliedFraction = config.floatingWidthFraction
    }

    public func refreshLayout(preservingFrame: Bool = false, appTransition: Bool = false) {
        guard !state.isUserEditing, NSApp != nil else { return }
        if appliedMode != modeStore.viewMode || appliedPosition != config.position ||
           appliedDensity != config.density || appliedFraction != config.floatingWidthFraction {
            rememberLayout()
            if !preservingFrame && appliedRule?.frame == nil {
                let frame = defaultFrame()
                if !appTransition && baseline == nil { saveFrame(frame) }
                hudPanel?.setFrame(clamped(frame), display: true)
            }
        }
        if config.isHUDVisible && hudPanel == nil { showHUD() }
    }

    public func resetFloatingPosition() {
        defaults.removeObject(forKey: Self.frameKey)
        savedFrame = nil
        hudPanel?.setFrame(clamped(defaultFrame()), display: true)
    }

    func fitWhisper(_ metrics: MiniBoxScaleMetrics) {
        guard let panel = hudPanel, panel.frame.height <= 68 else { return }
        var frame = panel.frame
        let height = min(68, max(48, ceil(metrics.controlHeight(42) + 6)))
        guard frame.height < height else { return }
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        panel.setFrame(clamped(frame), display: true)
    }

    private var currentFrame: NSRect {
        if let panel = hudPanel { return panel.frame }
        if isMaximized { return clamped(visibleFrame.insetBy(dx: 28, dy: 28)) }
        if let temporaryFrame { return temporaryFrame }
        return appliedRule?.frame ?? savedFrame ?? defaultFrame()
    }

    static func decisionFrame(in visible: NSRect, itemCount: Int, textScale: CGFloat) -> NSRect {
        let split = visible.width >= 1200 && (itemCount > 1 || textScale > 1.15)
        let boost = min(1.38, 1 + max(0, textScale - 1) * 0.85)
        let width = split ? min(visible.width - 64, 1024 * boost) : min(632, 560 * boost)
        let height = min(visible.height - 48, (split ? 720 : 680) * boost)
        let frame = NSRect(x: visible.midX - width / 2, y: visible.maxY - height - (visible.height - height) * 0.35,
                           width: width, height: height)
        return TickerSurfaceGeometry.clampFrame(frame, spec: spec, in: visible)
    }

    func expandTemporarily(waking: Bool = false) {
        guard waking || config.isHUDVisible else { return }
        let original = currentFrame
        var frame = original
        let needsRoom = frame.height < 220 || (waking && (frame.width < 460 || frame.height < 540))
        // A second arrival can widen a temporary Inbox, but never move a user's edited or repositioned panel.
        let temporaryInbox = frame == temporaryFrame && frame.width < 640
        if waking, !isMaximized, !hasUnsavedUserDraft, (needsRoom || !isVisible || temporaryInbox),
           NSApp != nil, let visible = activeScreen()?.visibleFrame, visible.width >= 1100 {
            let target = Self.decisionFrame(in: visible, itemCount: visibleItems.count,
                                            textScale: config.displayScale.metrics(.ticker).text)
            if needsRoom || !isVisible || target.width > frame.width {
                frameBeforeTemporaryExpand = frameBeforeTemporaryExpand ?? frame
                frame = target
            }
        } else if needsRoom && frameBeforeTemporaryExpand == nil {
            frameBeforeTemporaryExpand = frame
            frame = presetFrame(.inbox)
        }
        if frame != original {
            temporaryFrame = frame
            modeStore.temporaryMode = frame.width >= 640 ? .focus : .inboxStack
            rememberLayout()
        }
        if waking {
            presentFloating(clamped(frame), autoWake: true)
        } else if let panel = hudPanel, panel.frame != frame {
            panel.setFrame(frame, display: true, animate: true)
        }
    }

    func restoreTemporaryFrame() {
        guard let frame = frameBeforeTemporaryExpand else { return }
        frameBeforeTemporaryExpand = nil
        temporaryFrame = nil
        frameBeforeMaximize = nil
        modeStore.temporaryMode = nil
        rememberLayout()
        hudPanel?.setFrame(frame, display: true)
    }

    private func saveFrame(_ frame: NSRect) {
        guard frameBeforeTemporaryExpand == nil else { return }
        savedFrame = frame
        defaults.set(NSStringFromRect(frame), forKey: Self.frameKey)
    }

    func beginGesture() { frameBeforeGesture = hudPanel?.frame }

    func finishGesture(_ frame: NSRect) {
        guard let previous = frameBeforeGesture else { return }
        frameBeforeGesture = nil
        if previous.size != frame.size && isMaximized {
            frameBeforeMaximize = nil
            modeStore.temporaryMode = temporaryFrame == nil ? nil : (frame.width >= 640 ? .focus : .inboxStack)
            rememberLayout()
        }
        // Native moves may deliberately straddle two displays. Only constrain custom resizes.
        let final = previous.size == frame.size ? frame : clamped(frame)
        guard previous != final else { return }
        var before = rule
        before.frame = previous
        if hudPanel?.frame != final { hudPanel?.setFrame(final, display: true) }
        if baseline?.frame == nil { saveFrame(final) }
        MiniBoxAppContextStore.shared.suggestSurface(before: before, after: rule)
    }

    var activeDisplayFrame: NSRect { currentFrame }

    var rule: MiniBoxSurfaceRule {
        let scale = config.displayScale.local(.ticker)
        let restingFrame = frameBeforeTemporaryExpand ?? currentFrame
        return .init(frame: restingFrame, filters: state.pinnedFilters,
                     mute: state.muteInformational, readingScale: scale.readingScale, density: scale.density)
    }

    func apply(_ rule: MiniBoxSurfaceRule) {
        if let filters = rule.filters { state.pinnedFilters = filters }
        if let mute = rule.mute { state.muteInformational = mute }
        if let frame = rule.frame { hudPanel?.setFrame(clamped(frame), display: true) }
    }

    var hasProfileFrame: Bool { appliedRule?.frame != nil }

    func applyProfile(_ target: MiniBoxSurfaceRule?, forBundleID bundleID: String? = nil) {
        if state.isUserEditing {
            deferredProfile = { [weak self] in self?.applyProfile(target, forBundleID: bundleID) }
            return
        }
        let sameRule = (target == appliedRule)
        let sameApp = (bundleID == nil || bundleID == appliedProfileBundleID)
        if sameRule && sameApp { return }
        if sameRule {
            // Switching between two distinct apps that share identical saved rules must still reset
            // any unsaved temporary zoom/filter drift from the previous app back to the saved rule.
            appliedProfileBundleID = bundleID
            config.displayScale.applyProfile(target, restoringExample: nil)
            if let target { apply(target) }
            return
        }

        let previous = appliedRule
        let live = rule
        let pendingOffer = MiniBoxAppContextStore.shared.suggestion

        // Capture and restore each surface field independently so entering a partial (e.g. frame-only)
        // profile never snapshots or clobbers unrelated live filters/mute changed before a fuller profile activates.
        if previous?.frame != nil {
            if target?.frame == nil {
                if let saved = baseline?.frame { hudPanel?.setFrame(clamped(saved), display: true) }
                baseline?.frame = nil
            }
        } else if target?.frame != nil {
            var nextBaseline = baseline ?? MiniBoxSurfaceRule()
            nextBaseline.frame = pendingOffer?.before.frame ?? live.frame ?? savedFrame ?? defaultFrame()
            if let offer = pendingOffer, offer.before.frame != offer.after.frame, let frame = nextBaseline.frame {
                saveFrame(frame)
            }
            baseline = nextBaseline
        }

        if previous?.filters != nil {
            if target?.filters == nil {
                if let saved = baseline?.filters { state.pinnedFilters = saved }
                baseline?.filters = nil
            }
        } else if target?.filters != nil {
            var nextBaseline = baseline ?? MiniBoxSurfaceRule()
            nextBaseline.filters = pendingOffer?.before.filters ?? live.filters
            baseline = nextBaseline
        }

        if previous?.mute != nil {
            if target?.mute == nil {
                if let saved = baseline?.mute { state.muteInformational = saved }
                baseline?.mute = nil
            }
        } else if target?.mute != nil {
            var nextBaseline = baseline ?? MiniBoxSurfaceRule()
            nextBaseline.mute = pendingOffer?.before.mute ?? live.mute
            baseline = nextBaseline
        }

        if baseline == MiniBoxSurfaceRule() { baseline = nil }
        // The display store retains each underlying field (including inherited nil) independently.
        config.displayScale.applyProfile(target, restoringExample: pendingOffer)
        appliedRule = target
        appliedProfileBundleID = bundleID
        if let target { apply(target) }
    }

    func undoExample() {
        let current = rule
        guard let prior = MiniBoxAppContextStore.shared.undoSurface(current: current) else { return }
        apply(prior)
        var local = config.displayScale.local(.ticker)
        if prior.readingScale != current.readingScale { local.readingScale = prior.readingScale }
        if prior.density != current.density { local.density = prior.density }
        config.displayScale.replace(.ticker, with: local)
        if baseline?.frame == nil, let frame = prior.frame, frame != current.frame { saveFrame(frame) }
    }

    func resume() {
        frozenItems = nil
        finishEditing()
    }

    func finishEditing() {
        state.isUserEditing = false
        let pending = deferredProfile
        deferredProfile = nil
        pending?()
    }

    public func startVoice() {
        if !isVisible && !state.detached && bus.isPrismAvailable {
            bus.dock()
        } else if !isVisible { showHUD(userInitiated: true) }
        toggleVoice()
    }

    public func presentQuickPost() {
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
        MiniBoxWindowDragInstaller.install(on: panel)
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

// One monitor per visible surface, scoped to its host even when docked alongside Prism.
@MainActor @Observable
final class TickerTimeScrub {
    private(set) var isTimeScrubbing = false
    @ObservationIgnored private var monitor: Any?

    static func allowsSpace(firstResponder: NSResponder?) -> Bool {
        !(firstResponder is NSTextView || firstResponder is NSTextField || firstResponder is NSTextInputClient)
            && (firstResponder as? NSControl)?.currentEditor() == nil
    }

    func start(host: TickerHostWindowBox, hasHistory: @escaping @MainActor () -> Bool) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self, weak host] event in
            guard let self, event.keyCode == 49, let window = host?.window,
                  event.window === window, window.isKeyWindow else { return event }
            let allowed = Self.allowsSpace(firstResponder: window.firstResponder)
            if event.type == .keyUp || !allowed {
                let consumed = self.isTimeScrubbing && allowed
                self.reset()
                return consumed ? nil : event
            }
            guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  !event.isARepeat || self.isTimeScrubbing, hasHistory() else { return event }
            self.isTimeScrubbing = true
            return nil
        }
    }

    func reset() { isTimeScrubbing = false }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        reset()
    }
}

// MARK: - Non-Activating Borderless Panels


private final class TickerHUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private var triageController: TickerHUDController? {
        guard isKeyWindow, !(firstResponder is NSTextView), !(firstResponder is NSTextField) else { return nil }
        return delegate as? TickerHUDController
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           event.charactersIgnoringModifiers == "z", triageController?.undoArchive() == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let controller = triageController,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "j", "\u{f701}": controller.moveSelection(by: 1); return
            case "k", "\u{f700}": controller.moveSelection(by: -1); return
            case "e", "\u{7f}", "\u{8}", "\u{f728}":
                if let item = controller.store.items.first(where: { $0.id == controller.state.selectedItemID }) {
                    if !event.isARepeat { controller.archiveItem(item) }
                    return
                }
            default: break
            }
        }
        super.sendEvent(event)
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

// MARK: - Apple-Native Theme Palette

struct TickerHUDPalette {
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
            return Color(red: 12 / 255, green: 14 / 255, blue: 19 / 255).opacity(0.97)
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
        case .obsidianGlass: return Color.white.opacity(0.10)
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
        case .obsidianGlass: return Color.white.opacity(0.045)
        case .frostedLight: return Color.black.opacity(0.055)
        case .adaptiveSystem: return Color.primary.opacity(0.06)
        case .notchRibbon: return Color.white.opacity(0.06)
        case .amberTerminal: return Color(red: 0.95, green: 0.86, blue: 0.70).opacity(0.07)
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
            .miniBoxWindowDragHandle()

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
        .miniBoxWindowDragHandle(headerHeight: 44)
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
        title: TickerAILayerEngine.shared.cleanLayer1Title(for: item),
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

typealias TickerHeaderDragArea = MiniBoxWindowDragRegion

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
