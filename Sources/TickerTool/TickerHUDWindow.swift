import AppKit
import MiniBoxCore
import Observation
import SwiftUI

/// Where the bottom composer of a Radar card sends the user's message.
public enum TickerTalkTarget: String, Equatable, Sendable {
    case localAI
    case worker
}

/// One Radar: what it shows and, for the floating one, its window. The Radar inside MiniBox is a second instance.
/// Both read the same store, and nothing the user does in one changes the other.
@MainActor @Observable
public final class TickerHUDController: NSObject, NSWindowDelegate {
    public let place: TickerRadarPlace
    let store: TickerStore
    let storyController: TickerStoryController
    let config: TickerConfigStore
    let state: MiniBoxSurfaceState
    let urgency: TickerUrgencyStore
    let voice = TickerVoiceInputController(onDeviceOnly: true)
    let decisionVoice = TickerVoiceInputController(onDeviceOnly: true)
    var selectionGeneration: UInt64 = 0

    /// True until the user moves to another item or command. An item that was already open does not block its own command.
    public func canApplyCommand(_ generation: UInt64) -> Bool { generation == selectionGeneration }

    /// Gives an undeliverable command back to the user instead of losing it.
    public func returnCommand(_ text: String, reason: String) {
        if command.isEmpty { command = text }
        openCommand()
        ToastHUD.shared.show(title: "Comando não enviado", subtitle: reason,
                             symbolName: "exclamationmark.triangle", accent: MiniBoxTheme.signalAmber)
    }
    public let reader: TickerReader
    public let handsFree: TickerHandsFreeCoordinator
    var engine = TickerAILayerEngine.shared
    var command = ""
    var commandOpen = false
    var commandUndo: TickerHUDUndo?
    var frozenItems: [TickerItem]?
    var incomingDecisionID: UUID?
    var focusPreviewID: UUID?
    var focusOrder: TickerFocusOrder {
        TickerFocusOrder(displayItems, selection: focusPreviewID, placement: reader.placement, beingRead: { [reader] item in
            reader.isReading(item) && !item.requestedByUser && !item.isPinned
        })
    }
    /// The item the user answered last. The bar shows its receipt for two minutes (longer if overdue without receipt).
    var answeredID: UUID?
    /// Overdue response revisions explicitly dismissed by the user from the persistent bar attention row.
    var dismissedOverdueResponseIDs: Set<UUID> = []
    /// The card that just sent the user's words. It says so for a moment, then leaves.
    var sentID: UUID?
    /// Answers sent from a row of the Lista. A sent row confirms in place for a moment, then moves to "Vale saber".
    var inlineSends: [UUID: TickerInlineSend] = [:]
    @ObservationIgnored var inlineSendTasks: [UUID: Task<Void, Never>] = [:]
    /// Choices waiting in their undo window (open card, Teatro, Lista rows). Nothing is sent before the window ends.
    let choiceUndo = TickerChoiceUndo()
    @ObservationIgnored private var leaveTask: Task<Void, Never>?
    /// Where the window is going while it moves by itself.
    @ObservationIgnored private var movingTo: NSRect?
    var showFiltered: Bool {
        // Choosing a source explicitly shows its whole badge count until the user sets a preference.
        get { layout.filteredExpanded ?? (channelFilter.selectedAI != nil) }
        set { layout.filteredExpanded = newValue }
    }
    var showingOutside = false
    /// Per-AI channel plus date, type and status. Empty by default, so the Radar shows what it always showed.
    var channelFilter = TickerAIChannelFilterState()
    var lens: TickerRadarLens?

    /// An explicit source or saved view browses the active board even when focus hides it.
    /// Date, type and status narrow both the badge and the rows, including archive-only searches.
    private var channelPool: [TickerItem] {
        var filters = channelFilter
        filters.selectedAI = nil
        return filters.filter(store.activeItems, archived: store.archivedItems, now: Date())
    }

    var channelSummaries: [TickerAIChannelSummary] {
        channelFilter.channels(from: channelPool, archived: [])
    }

    var browsing: Bool { channelFilter.isActive || lens != nil }

    var displayItems: [TickerItem] {
        if let source = channelFilter.selectedAI { return channelPool.filter { $0.sourceKey == source } }
        if let lens { return channelPool.filter(lens.matches) }
        if channelFilter.isActive { return channelPool }
        return frozenItems ?? visibleItems
    }

    func browse(source: String? = nil, lens: TickerRadarLens? = nil) {
        closeDetail()
        channelFilter.selectedAI = source
        self.lens = lens
        layout.view = lens == .sources ? .columns : .list
    }

    private var lastArchiveIDs: Set<UUID> = []
    /// What the Foco says after Arquivar (W16X): "Próximo · 2 de 5 · de Agente Exemplo" for a moment, or "Tudo lido".
    private(set) var archiveHandoff: TickerArchiveHandoff?
    /// The Foco card that left with the last Arquivar, so Desfazer puts it back in front.
    @ObservationIgnored private var archivedFront: UUID?
    @ObservationIgnored private var archiveHandoffTask: Task<Void, Never>?
    private var archivedSelection: UUID?
    private(set) var archiveNoticeCount = 0
    @ObservationIgnored private var archiveNoticeTask: Task<Void, Never>?
    @ObservationIgnored private var answeredTask: Task<Void, Never>?
    /// The window was hidden and an arrival opened it. It may hide again by itself.
    private var wokeItself = false
    public var routeCommand: ((String, TickerItem?, UInt64) async -> Void)?
    public var onOpenAISettings: (@MainActor () -> Void)?
    private var hudPanel: TickerHUDPanel?
    private var quickPostPanel: TickerQuickPostPanel?
    public let presentationMode: MiniBoxPresentationModeStore
    @ObservationIgnored var fluid: TickerFluidCoordinator!
    /// The controller Teatro speaks through. The main window's Radar points at the detached Radar's controller, so a
    /// Teatro opened from either window keeps one reply target, one sent mark and one dictation state. Nil: this one.
    @ObservationIgnored weak var theaterOwner: TickerHUDController?
    /// The Teatro lens of the main window (W16W): the card on stage and the lens Esc goes back to. Nil: another lens.
    var theaterLens: TickerTheaterLensState?
    /// The main window's Radar surface while it is on screen, so `openTheater(_:)` knows it can stage the card there.
    @ObservationIgnored var surfaceHost: TickerHostWindowBox?
    private var expiryTimer: Timer?
    private var frameBeforeGesture: NSRect?
    private var frameBeforeTemporaryExpand: NSRect?
    private var temporaryFrame: NSRect?
    private var frameBeforeMaximize: NSRect?
    public var isMaximized: Bool {
        if place == .floating && presentationMode.isFluid {
            return fluid.isReadingMaximized
        }
        return frameBeforeMaximize != nil
    }
    /// The only geometry that survives a restart.
    private var savedFrame: NSRect? { defaults.string(forKey: Self.frameKey).map(NSRectFromString) }
    /// The Radar's own preferences; the Teatro keeps its remembered toggles here too (minibox.ticker.*).
    let defaults: UserDefaults
    /// The view and its options, kept for this place only.
    var layout: TickerRadarLayout { didSet { if layout != oldValue { layout.save(place, to: defaults) } } }
    /// Optional explicit AI model chosen in the Radar card composer (`nil` = private M5 Max / local Mac).
    var selectedTalkModel: MiniBoxAIProfile? {
        didSet { saveTalkModel() }
    }
    /// Explicit destination for the Radar card composer: seamless chat with the user's AI vs direct reply to the worker.
    var talkTarget: TickerTalkTarget = .localAI
    /// Items the user explicitly pinned to stay open on screen even after answering (instead of auto-leaving in 850ms).
    var keepOpenItemIDs: Set<UUID> = []
    private let archiveObserverID = UUID()
    private var isLocallyArchiving = false

    func isKeptOpen(_ id: UUID) -> Bool {
        keepOpenItemIDs.contains(id)
    }

    func toggleKeepOpen(_ id: UUID) {
        if keepOpenItemIDs.contains(id) {
            keepOpenItemIDs.remove(id)
        } else {
            keepOpenItemIDs.insert(id)
        }
    }
    static var frameKey: String { "minibox.ticker.surfaceFrame.\(MiniBoxWindowPolicy.displaySet)" }
    private static let talkModelKey = "minibox.ticker.talkModelProfile"

    /// 1 to 5, in the order of the segment's icons, the same in the main window and the detached one (TickerLensKeys).
    func presentView(key: String) -> Bool {
        chooseLens(key: key, modifiers: [], typing: false)
    }

    static let minSize = NSSize(width: 360, height: 48)
    static func minimumSize(_ metrics: MiniBoxScaleMetrics) -> NSSize {
        NSSize(width: ceil(minSize.width * max(1, metrics.text) / 8) * 8, height: minSize.height)
    }
    static let maxSize = NSSize(width: 4000, height: 2400)

    public convenience init(store: TickerStore, config: TickerConfigStore, urgency: TickerUrgencyStore = .shared,
                            place: TickerRadarPlace = .floating, defaults: UserDefaults = .standard) {
        self.init(store: store, config: config, urgency: urgency, place: place, defaults: defaults, reader: .shared)
    }

    init(store: TickerStore, config: TickerConfigStore, urgency: TickerUrgencyStore = .shared,
         place: TickerRadarPlace = .floating, defaults: UserDefaults = .standard, reader: TickerReader) {
        self.store = store
        storyController = TickerStoryController(defaults: defaults)
        handsFree = TickerHandsFreeCoordinator(defaults: defaults)
        handsFree.whisperPlayer.briefSource = reader
        self.defaults = defaults
        self.reader = reader
        self.config = config
        self.urgency = urgency
        self.place = place
        state = MiniBoxSurfaceState(defaults: defaults)
        layout = .load(place, from: defaults)
        let isShared = (defaults === UserDefaults.standard)
        presentationMode = isShared ? .shared : MiniBoxPresentationModeStore(defaults: defaults)
        super.init()
        fluid = TickerFluidCoordinator(
            controller: self,
            scene: isShared ? .shared : FluidSceneCoordinator(defaults: defaults)
        )
        if let data = defaults.data(forKey: Self.talkModelKey),
           let decoded = try? JSONDecoder().decode(MiniBoxAIProfile.self, from: data), MiniBoxPrivateEndpoint.isPrivate(decoded) {
            selectedTalkModel = decoded
        }
        voice.onTranscript = { [weak self] text, _ in self?.command = text }
        store.registerArchiveObserver(id: archiveObserverID, owner: self) { [weak self] archivedIDs in
            self?.reconcileArchivedExternally(archivedIDs)
        }
    }

    private func reconcileArchivedExternally(_ ids: Set<UUID>) {
        guard !isLocallyArchiving, !ids.isEmpty else { return }
        keepOpenItemIDs.subtract(ids)
        frozenItems?.removeAll { ids.contains($0.id) }
        if let incomingDecisionID, ids.contains(incomingDecisionID) { self.incomingDecisionID = nil }
        if let answeredID, ids.contains(answeredID) { self.answeredID = nil }
        if let selectedID = state.selectedItemID, ids.contains(selectedID) {
            closeDetail()
        }
    }

    private func saveTalkModel() {
        guard let selectedTalkModel, MiniBoxPrivateEndpoint.isPrivate(selectedTalkModel) else {
            defaults.removeObject(forKey: Self.talkModelKey)
            return
        }
        var sanitized = selectedTalkModel
        sanitized.apiKey = ""
        if let data = try? JSONEncoder().encode(sanitized) {
            defaults.set(data, forKey: Self.talkModelKey)
        }
    }

    /// The order on screen. J and K never stop on a row that is not visible.
    private var queueOrder: [UUID] { queue.map(\.id) }

    func moveSelection(by step: Int) {
        let ids = queueOrder
        let selected = state.selectedItemID
        let storyID = selected.flatMap { storyController.story(for: $0)?.id }
        let current = ids.firstIndex { $0 == selected } ?? ids.firstIndex {
            presentation == .list && storyController.storyGroupingEnabled && storyID != nil &&
                storyController.story(for: $0)?.id == storyID
        }
        let index = current.map { $0 + step } ?? (step > 0 ? 0 : ids.count - 1)
        guard ids.indices.contains(index), let item = store.activeItems.first(where: { $0.id == ids[index] }) else { return }
        open(item, keeping: ids)
    }

    private func open(_ item: TickerItem, keeping order: [UUID], byUser: Bool = true) {
        open(item, byUser: byUser)
        // Marking a decision viewed updates its timestamp. Keep J/K moving forward.
        let position = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        frozenItems?.sort { position[$0.id, default: .max] < position[$1.id, default: .max] }
    }

    func archiveItem(_ item: TickerItem) {
        let order = queueOrder
        let deck = layout.view == .focus ? focusOrder : nil
        defer { if let deck { noteArchiveHandoff(deck, archived: [item.id]) } }
        let wasRead = item.isRead
        keepOpenItemIDs.remove(item.id)
        isLocallyArchiving = true
        let archivedItem = store.archive(id: item.id)
        isLocallyArchiving = false
        guard let archived = archivedItem else {
            // Even if already removed or expired from the store, immediately clear stale UI state so Archive never feels stuck.
            frozenItems?.removeAll { $0.id == item.id }
            if incomingDecisionID == item.id { incomingDecisionID = nil }
            if answeredID == item.id { answeredID = nil }
            if state.selectedItemID == item.id { closeDetail() }
            return
        }
        reader.recordArchived(archived, wasRead: wasRead)
        didArchive([archived], order: order)
    }

    func archiveCompleted(group: [UUID]? = nil) {
        let order = queueOrder
        isLocallyArchiving = true
        let batch = group.map { store.archiveGroup(Set($0)) } ?? store.archiveCompletedAndRead()
        isLocallyArchiving = false
        didArchive(batch, order: order)
    }

    private func didArchive(_ batch: [TickerItem], order: [UUID]) {
        guard !batch.isEmpty else { return }
        let ids = Set(batch.map(\.id))
        lastArchiveIDs = ids
        keepOpenItemIDs.subtract(ids)
        archivedSelection = state.selectedItemID.flatMap { ids.contains($0) ? $0 : nil }
        frozenItems?.removeAll { ids.contains($0.id) }
        if let incomingDecisionID, ids.contains(incomingDecisionID) { self.incomingDecisionID = nil }
        if let answeredID, ids.contains(answeredID) { self.answeredID = nil }
        archiveNoticeCount = batch.count
        archiveNoticeTask?.cancel()
        archiveNoticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.archiveNoticeCount = 0
        }
        guard let archivedSelection else { return }
        let current = displayItems
        if place == .floating && presentationMode.isFluid {
            // In Modo Livre, advance only if another waiting or unread card needs attention; otherwise close cleanly.
            let nextAttention = current.first { reader.placement($0) == .needsYou || (!$0.isRead && reader.placement($0) != .filtered) }
            if let nextAttention {
                open(nextAttention, keeping: order, byUser: false)
            } else {
                closeDetail()
            }
            return
        }
        let remaining = Set(current.map(\.id))
        let next: UUID?
        if let index = order.firstIndex(of: archivedSelection) {
            next = order.dropFirst(index + 1).first(where: remaining.contains)
                ?? order.prefix(index).last(where: remaining.contains)
        } else {
            next = current.first?.id
        }
        if let item = current.first(where: { $0.id == next }) ?? current.first {
            open(item, keeping: order, byUser: false)
        } else {
            closeDetail()
        }
    }

    /// The Foco after Arquivar (W16X): the next card comes to the front and says where it stands, or the deck says
    /// "Tudo lido". The label leaves after `TickerArchiveHandoff.labelDuration`; Desfazer removes it at once.
    private func noteArchiveHandoff(_ deck: TickerFocusOrder, archived: Set<UUID>) {
        let front = deck.item(at: 0)?.id
        guard let front, archived.contains(front), !store.activeItems.contains(where: { $0.id == front }) else { return }
        let before = (0..<deck.items.count).compactMap { deck.item(at: $0) }
        if focusPreviewID == front { focusPreviewID = nil }
        let after = TickerFocusOrder(displayItems, selection: nil, placement: reader.placement,
                                     beingRead: { [reader] item in reader.isReading(item) && !item.requestedByUser && !item.isPinned })
        let handoff = TickerArchiveHandoff.after(archiving: archived, before: before, front: front, after: after.items)
        if case .next(let id, _, _, _) = handoff { focusPreviewID = id }
        archivedFront = front
        archiveHandoff = handoff
        archiveHandoffTask?.cancel()
        guard case .next = handoff else { return }
        archiveHandoffTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(TickerArchiveHandoff.labelDuration))
            guard !Task.isCancelled, let self, case .next = self.archiveHandoff else { return }
            self.archiveHandoff = nil
        }
    }

    @discardableResult
    func restoreArchive(_ ids: Set<UUID>) -> Bool {
        guard store.restoreArchived(ids: ids) else { return false }
        archiveHandoffTask?.cancel()
        archiveHandoff = archiveHandoff?.afterRestore(ids)
        if let archivedFront, ids.contains(archivedFront) {
            focusPreviewID = archivedFront
            self.archivedFront = nil
        }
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

    public var isVisible: Bool {
        if place == .floating && presentationMode.isFluid {
            return fluid.isVisible
        }
        return hudPanel?.isVisible == true
    }

    public func togglePresentationMode() {
        setPresentationMode(presentationMode.isFluid ? .classic : .fluid)
    }

    /// Switches between Modo Livre (independent floating silhouettes) and Modo Clássico without dropping selection, draft, or in-flight sends.
    public func setPresentationMode(_ target: MiniBoxPresentationMode) {
        guard presentationMode.mode != target else { return }
        let wasVisible = isVisible
        let selectedID = state.selectedItemID
        let openItem = selectedID.flatMap { id in
            (frozenItems ?? visibleItems).first(where: { $0.id == id })
                ?? store.items.first(where: { $0.id == id })
        }

        // Tear down the outgoing floating host cleanly without calling endEditing() or clearing drafts.
        if place == .floating {
            if presentationMode.isFluid {
                fluid.hideAll(immediate: true)
            } else if let panel = hudPanel {
                hudPanel = nil
                MiniBoxUnifiedSurfaceBus.shared.notifySurfaceHidden(window: panel)
                panel.orderOut(nil)
                panel.contentView = nil
                panel.close()
            }
        }

        presentationMode.mode = target
        guard place == .floating, wasVisible else { return }
        config.isHUDVisible = true
        if target == .fluid {
            fluid.showStrip(userInitiated: true)
            if let openItem {
                fluid.openReading(for: openItem)
            }
        } else {
            presentFloating(clamped(savedFrame ?? frame(for: openItem != nil ? layout.view : .bar)))
            if openItem != nil {
                expandTemporarily()
            }
        }
    }

    /// The bar is a thin window. Every other view is a choice that stays when the window becomes thin.
    public var presentation: TickerHUDPresentation {
        guard place == .floating else { return layout.view }
        return (frameBeforeTemporaryExpand ?? currentFrame).height <= TickerHUDPresentation.maxBarHeight ? .bar : layout.view
    }

    public func toggleHUD() {
        if isVisible { hideHUD() } else { showHUD(userInitiated: true) }
    }

    /// Shows the items, not only the thin bar. It never hides a Radar that is already on screen.
    public func openForReading() {
        showHUD(userInitiated: true)
        if place == .floating && presentationMode.isFluid {
            if state.selectedItemID == nil,
               let lead = visibleItems.first(where: { reader.placement($0) == .needsYou }) ?? visibleItems.first {
                open(lead)
            }
            return
        }
        expandTemporarily()
    }

    /// The visible frame of the screen under the pointer. Tests pin it, so the real mouse moving to another
    /// monitor mid-test cannot summon the Radar there.
    @ObservationIgnored var pointerScreenFrameOverride: NSRect?

    private var visibleFrame: NSRect {
        if let pinned = pointerScreenFrameOverride { return pinned }
        return (NSApp == nil ? nil : activeScreen()?.visibleFrame) ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    /// The size the detached window opens with in a view before the user gives it one: larger text, a larger window.
    static func firstFloatingSize(_ presentation: TickerHUDPresentation, text: CGFloat) -> CGSize {
        let size = presentation.firstSize
        let boost = min(1.38, 1 + (max(1, text) - 1) * 0.85)
        return CGSize(width: MiniBoxWindowLayout.grid(size.width * boost), height: MiniBoxWindowLayout.grid(size.height * boost))
    }

    private func frame(for presentation: TickerHUDPresentation) -> NSRect {
        let anchor = hudPanel?.frame ?? savedFrame
        let visible: NSRect = {
            if let anchor, NSApp != nil, let home = MiniBoxWindowPlacement.homeOnScreens(for: anchor) {
                return home
            }
            return visibleFrame
        }()
        var size = presentation.firstSize
        if presentation == .bar {
            size.width = min(size.width, visible.width * 0.68)
        } else {
            size = layout.sizes[presentation.rawValue] ?? Self.firstFloatingSize(presentation, text: config.displayScale.metrics.text)
            size = CGSize(width: min(visible.width - 48, size.width), height: min(visible.height - 48, size.height))
        }
        let resolvedAnchor = anchor
            ?? NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 12, width: size.width, height: size.height)
        return clampFrame(NSRect(x: resolvedAnchor.midX - size.width / 2, y: resolvedAnchor.maxY - size.height,
                                 width: size.width, height: size.height), in: visible)
    }

    public func toggleMaximize() {
        guard place == .floating else { return }
        if presentationMode.isFluid {
            fluid.toggleMaximizeReading()
            return
        }
        let target: NSRect
        if let restored = frameBeforeMaximize {
            frameBeforeMaximize = nil
            target = clamped(restored)
        } else {
            frameBeforeMaximize = currentFrame
            let targetScreen = anchorScreen ?? activeScreen()
            let visible = targetScreen?.visibleFrame ?? visibleFrame
            target = clampFrame(visible.insetBy(dx: 24, dy: 20), in: visible)
        }
        presentFloating(target, animate: true)
    }

    /// Screen currently hosting this Radar controller (card, strip, HUD, or main window) so Teatro & Maximize stay on the same display.
    var anchorScreen: NSScreen? {
        guard NSApp != nil else { return nil }
        let candidateRect: CGRect? = {
            if place == .floating && presentationMode.isFluid {
                return fluid.activeAnchorFrame
            }
            if let hudFrame = hudPanel?.frame {
                return hudFrame
            }
            return NSApp.keyWindow?.frame ?? NSApp.mainWindow?.frame
        }()
        if let rect = candidateRect {
            let center = CGPoint(x: rect.midX, y: rect.midY)
            if let match = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
                return match
            }
            if let bestOverlap = NSScreen.screens
                .map({ ($0, $0.frame.intersection(rect)) })
                .filter({ !$0.1.isNull && !$0.1.isEmpty })
                .max(by: { ($0.1.width * $0.1.height) < ($1.1.width * $1.1.height) })?.0 {
                return bestOverlap
            }
        }
        return activeScreen()
    }

    /// Changes the view. The floating window takes the size the user last gave to that view.
    /// An agent request never interrupts an edit or opens a hidden window.
    public func present(_ presentation: TickerHUDPresentation, userInitiated: Bool = true) {
        guard userInitiated || !isProtected, place == .floating || presentation != .bar else { return }
        // Teatro is a lens of the main window only; the detached window opens the Teatro window, as before (W16W).
        if presentation == .theater {
            if userInitiated { openTheater() }
            return
        }
        // An agent never takes the stage from under the user; the user's own lens choice leaves the Teatro.
        if theaterLens != nil {
            guard userInitiated else { return }
            theaterLens = nil
        }
        if userInitiated { wokeItself = false }
        // Every entry into Foco starts on the deck, even when the same view is chosen again.
        if presentation == .focus, let selected = state.selectedItemID { focusPreviewID = selected }
        if userInitiated || presentation == .focus { closeDetail() }
        if presentation != .bar {
            if presentation != .focus { focusPreviewID = nil }
            lens = nil
            if presentation != .list && presentation != .columns { channelFilter.clear() }
            layout.view = presentation
        }
        guard place == .floating else { return }
        if isMaximized, presentation != .bar { return }
        let target = frame(for: presentation)
        frameBeforeTemporaryExpand = nil
        temporaryFrame = nil
        frameBeforeMaximize = nil
        saveFrame(target)
        if userInitiated || isVisible { presentFloating(target, animate: userInitiated) }
    }

    /// An arrival never opens a card, grows the window, moves it or takes the keyboard. It only becomes visible.
    func announce(_ item: TickerItem) {
        reader.recordShown(item)
        if state.selectedItemID != item.id { incomingDecisionID = item.id }
        guard !isVisible else { return }
        wokeItself = true
        if place == .floating && presentationMode.isFluid {
            config.isHUDVisible = true
            store.pruneExpired()
            startExpiryTimer()
            fluid.showStrip(userInitiated: false)
            return
        }
        presentFloating(frame(for: .bar))
    }

    /// Active answered items that escalated without an agent receipt and have not been dismissed by the user.
    func overdueAnsweredItems(now: Date = Date(), escalateAfter: TimeInterval = 60) -> [TickerItem] {
        store.activeItems.filter { item in
            guard let interaction = item.interaction,
                  let response = interaction.response,
                  !dismissedOverdueResponseIDs.contains(response.id) else { return false }
            let evaluation = TickerDeliveryPhase.evaluate(
                state: interaction,
                sender: item.source,
                hasLiveListener: false,
                now: now,
                escalateAfter: escalateAfter
            )
            return evaluation.needsEscalation
        }
        .sorted {
            ($0.interaction?.response?.respondedAt ?? .distantPast)
                < ($1.interaction?.response?.respondedAt ?? .distantPast)
        }
    }

    /// True while any active answered card still ticks elapsed time or approaches the 60 s escalation deadline.
    var hasPendingDeliveryTicks: Bool {
        store.activeItems.contains { item in
            guard let interaction = item.interaction, interaction.response != nil else { return false }
            return TickerDeliveryPhase.needsPeriodicRefresh(for: interaction)
        }
    }

    /// Single-evaluator delivery state for bar receipts and overdue attention rows.
    func barDeliveryEvaluation(
        for item: TickerItem,
        now: Date = Date(),
        escalateAfter: TimeInterval = 60
    ) -> TickerDeliveryPhase.Evaluation? {
        guard let interaction = item.interaction else { return nil }
        return TickerDeliveryPhase.evaluate(
            state: interaction,
            sender: item.source,
            hasLiveListener: false,
            now: now,
            escalateAfter: escalateAfter
        )
    }

    /// Dismisses the persistent overdue attention row for this exact response revision.
    func dismissOverdueAttention(for item: TickerItem) {
        if let responseID = item.interaction?.response?.id {
            dismissedOverdueResponseIDs.insert(responseID)
        }
        if answeredID == item.id {
            answeredID = nil
        }
    }

    /// Returns false when the answered item is overdue without a receipt so it persists past 120 s.
    func shouldClearAnsweredReceipt(
        for id: UUID,
        now: Date = Date(),
        escalateAfter: TimeInterval = 60
    ) -> Bool {
        guard let item = store.activeItems.first(where: { $0.id == id }),
              let interaction = item.interaction,
              let response = interaction.response,
              !dismissedOverdueResponseIDs.contains(response.id) else {
            return true
        }
        let evaluation = TickerDeliveryPhase.evaluate(
            state: interaction,
            sender: item.source,
            hasLiveListener: false,
            now: now,
            escalateAfter: escalateAfter
        )
        return !evaluation.needsEscalation
    }

    /// Keeps the receipt of the last answer in the bar, then gives the desktop back unless overdue without receipt.
    func showReceipt(of id: UUID) {
        answeredID = id
        answeredTask?.cancel()
        answeredTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled, let self else { return }
            guard shouldClearAnsweredReceipt(for: id) else { return }
            if answeredID == id { answeredID = nil }
            if wokeItself, presentation == .bar, !commandOpen, state.selectedItemID == nil,
               overdueAnsweredItems().isEmpty,
               !visibleItems.contains(where: { reader.placement($0) == .needsYou }) { hideHUD() }
        }
    }

    public func showHUD(userInitiated: Bool = false) {
        if place == .floating && presentationMode.isFluid {
            if userInitiated { wokeItself = false }
            else if isProtected { return }
            config.isHUDVisible = true
            store.pruneExpired()
            startExpiryTimer()
            fluid.showStrip(userInitiated: userInitiated)
            if let id = state.selectedItemID,
               let item = (frozenItems ?? visibleItems).first(where: { $0.id == id }) ?? store.items.first(where: { $0.id == id }) {
                fluid.openReading(for: item)
            }
            return
        }
        if userInitiated {
            wokeItself = false
            let pointerVisible = visibleFrame
            let candidate = savedFrame ?? frame(for: layout.view)
            let onPointerScreen = pointerVisible.contains(NSPoint(x: candidate.midX, y: candidate.midY))
            let target: NSRect
            if onPointerScreen {
                target = clamped(candidate)
            } else {
                // Summon Radar onto the monitor where the user just clicked instead of leaving it stranded on another screen.
                let size = candidate.size
                let summoned = NSRect(
                    x: (pointerVisible.midX - size.width / 2).rounded(),
                    y: (pointerVisible.maxY - size.height - 24).rounded(),
                    width: size.width.rounded(),
                    height: size.height.rounded()
                )
                target = clampFrame(summoned, in: pointerVisible)
                saveFrame(target)
            }
            presentFloating(target, animate: hudPanel != nil)
            return
        }
        guard !isProtected else { return }
        if hudPanel == nil { presentFloating(clamped(savedFrame ?? frame(for: .bar))) }
    }

    private func presentFloating(_ frame: NSRect, animate: Bool = false) {
        guard place == .floating else { return }
        config.isHUDVisible = true
        guard NSApp != nil else { return }
        let safeFrame = clamped(frame)
        if let panel = hudPanel {
            move(panel, to: safeFrame, animate: animate)
            // MiniBox is never the active app here. orderFront(nil) does nothing then; this one shows the panel
            // without taking the keyboard or the main window.
            panel.orderFrontRegardless()
            return
        }
        store.pruneExpired()
        startExpiryTimer()
        let panel = TickerHUDPanel(contentRect: safeFrame, styleMask: [.borderless, .nonactivatingPanel, .resizable],
                                   backing: .buffered, defer: false)
        panel.maxSize = Self.maxSize
        // Clear, so the Radar glass of `TickerSurfaceView` is the panel's only surface.
        MiniBoxWindowShellHost.prepare(panel)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.delegate = self
        hudPanel = panel
        let host = NSHostingView(rootView: TickerSurfaceView(controller: self))
        host.sizingOptions = []
        panel.contentView = host
        MiniBoxWindowDragInstaller.install(on: panel, policy: .init(
            onBegin: { [weak self] in self?.beginGesture() },
            onEnd: { [weak self] window in self?.finishGesture(window.frame) }
        ))
        MiniBoxWindowPolicy.shared.install(panel, minimum: Self.minimumSize(config.displayScale.metrics)) { [weak self, weak panel] frame, arranging in
            guard let self, let panel else { return }
            if arranging {
                self.beginGesture()
                self.finishGesture(frame)
            } else {
                let resting = self.savedFrame ?? frame
                self.frameBeforeMaximize = nil
                if self.frameBeforeTemporaryExpand != nil {
                    self.frameBeforeTemporaryExpand = self.clamped(resting)
                    self.temporaryFrame = frame
                }
                panel.setFrame(self.clamped(self.temporaryFrame ?? resting), display: true)
            }
        }
        panel.orderFrontRegardless()
    }

    public func windowWillStartLiveResize(_ notification: Notification) {
        if notification.object as? NSWindow === hudPanel { beginGesture() }
    }

    public func windowDidEndLiveResize(_ notification: Notification) {
        if let panel = hudPanel, notification.object as? NSWindow === panel { finishGesture(panel.frame) }
    }

    /// Copies one message that teaches any agent on this Mac to ask and report here.
    public func copyAgentInstruction() {
        NSPasteboard.general.clearContents()
        let copied = NSPasteboard.general.setString(MiniBoxAgentSkillInstaller.quickTalkToMePrompt(serverPort: config.mcpPort), forType: .string)
        ToastHUD.shared.show(title: copied ? "Instrução copiada" : "Não foi possível copiar",
                             subtitle: copied ? "Cole na conversa com a IA. Ela passa a falar com você aqui." : nil,
                             symbolName: copied ? "doc.on.clipboard.fill" : "exclamationmark.triangle.fill",
                             accent: copied ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
    }

    /// "Ouvir resumo" (`⌘⇧A`) for the open card or the lead waiting card.
    public func toggleAudioWhisper(for item: TickerItem? = nil) {
        let target = item
            ?? state.selectedItemID.flatMap { id in
                (frozenItems ?? visibleItems).first(where: { $0.id == id }) ?? store.items.first(where: { $0.id == id })
            }
            ?? visibleItems.first(where: { reader.placement($0) == .needsYou })
            ?? visibleItems.first
        guard let target else {
            handsFree.cancelWhisper()
            return
        }
        handsFree.triggerWhisper(for: target, placement: TickerReaderPlacement(reader.placement(target)))
    }

    public func hideHUD() {
        handsFree.cancelWhisper()
        config.isHUDVisible = false
        stopExpiryTimer()
        if place == .floating {
            fluid.hideAll(immediate: true)
        }
        if let panel = hudPanel {
            hudPanel = nil
            MiniBoxUnifiedSurfaceBus.shared.notifySurfaceHidden(window: panel)
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
        }
        frameBeforeMaximize = nil
        restoreTemporaryFrame()
        endEditing()
    }

    public func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === quickPostPanel {
            quickPostPanel = nil
            return
        }
        guard let panel = notification.object as? NSWindow, panel === hudPanel else { return }
        // The panel has no close button, so macOS closes it only when MiniBox quits or updates.
        // Keep the user's choice, so the window comes back at the next launch.
        let comesBack = config.isHUDVisible && !wokeItself
        hudPanel = nil
        hideHUD()
        config.isHUDVisible = comesBack
    }

    func endEditing() {
        handsFree.cancelWhisper()
        selectionGeneration += 1
        commandOpen = false
        voice.stopListening(commitFinal: false)
        decisionVoice.stopListening(commitFinal: false)
        if state.selectedItemID == nil { frozenItems = nil }
        finishEditing()
    }

    private func clampFrame(_ frame: NSRect, in visible: NSRect) -> NSRect {
        TickerSurfaceGeometry.clampFrame(frame, minSize: Self.minimumSize(config.displayScale.metrics), maxSize: Self.maxSize, in: visible)
    }

    /// The shared rule (MiniBoxWindowPlacement): whole on the monitor that shows at least 40 % of it, else centered on
    /// the pointer's monitor. A place on an unplugged monitor never comes back half off the screen.
    private func clamped(_ frame: NSRect) -> NSRect {
        guard NSApp != nil else { return clampFrame(frame, in: visibleFrame) }
        guard !MiniBoxWindowPlacement.screens.isEmpty else { return frame }
        return MiniBoxWindowPlacement.fitOnScreens(frame, minimum: Self.minimumSize(config.displayScale.metrics),
                                                   maximum: Self.maxSize, margin: 8)
    }

    public func resetFloatingPosition() {
        defaults.removeObject(forKey: Self.frameKey)
        frameBeforeTemporaryExpand = nil
        temporaryFrame = nil
        frameBeforeMaximize = nil
        layout.sizes = [:]
        if place == .floating && presentationMode.isFluid {
            fluid.resetPosition()
            return
        }
        let size = frame(for: layout.view).size
        let visible = visibleFrame
        hudPanel?.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 12,
                                  width: size.width, height: size.height), display: true)
    }

    func updateMinimumSize(_ metrics: MiniBoxScaleMetrics) {
        guard let panel = hudPanel else { return }
        MiniBoxWindowPolicy.shared.updateMinimum(Self.minimumSize(metrics), for: panel)
        if panel.frame.width < panel.minSize.width { panel.setFrame(clamped(panel.frame), display: true) }
    }

    func fitBar(_ metrics: MiniBoxScaleMetrics) {
        guard let panel = hudPanel, panel.frame.height <= TickerHUDPresentation.maxBarHeight else { return }
        var frame = panel.frame
        let height = min(TickerHUDPresentation.maxBarHeight, max(48, ceil(metrics.controlHeight(42) + 6)))
        guard frame.height < height else { return }
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        panel.setFrame(clamped(frame), display: true)
    }

    private var currentFrame: NSRect {
        if let panel = hudPanel { return movingTo ?? panel.frame }
        if isMaximized { return clamped(visibleFrame.insetBy(dx: 28, dy: 28)) }
        if let temporaryFrame { return temporaryFrame }
        return savedFrame ?? frame(for: .bar)
    }

    /// Gives a card room to be read, and goes back to the bar when the user closes it.
    func expandTemporarily() {
        guard place == .floating, config.isHUDVisible, frameBeforeTemporaryExpand == nil, currentFrame.height < 220 else { return }
        wokeItself = false
        frameBeforeTemporaryExpand = currentFrame
        let frame = self.frame(for: layout.view)
        temporaryFrame = frame
        if let hudPanel { move(hudPanel, to: frame, animate: true) }
    }

    func restoreTemporaryFrame() {
        guard let frame = frameBeforeTemporaryExpand else { return }
        frameBeforeTemporaryExpand = nil
        temporaryFrame = nil
        frameBeforeMaximize = nil
        if let hudPanel { move(hudPanel, to: frame, animate: true) }
    }

    /// Grows and shrinks from the top edge, in one continuous movement.
    private func move(_ panel: NSWindow, to frame: NSRect, animate: Bool) {
        guard (movingTo ?? panel.frame) != frame else { return }
        guard animate, panel.isVisible, panel.occlusionState.contains(.visible), !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            movingTo = nil
            return panel.setFrame(frame, display: true)
        }
        movingTo = frame
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
            panel.animator().setFrame(frame, display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                if self?.movingTo == frame { self?.movingTo = nil }
            }
        }
    }

    /// The words are on their way, so the card gives the screen back — unless the user pinned it to stay open.
    func leaveAfterSending(_ id: UUID) {
        guard !commandOpen, state.selectedItemID == id else { return }
        if keepOpenItemIDs.contains(id) {
            // Card stays on desk with its live receipt updated in place.
            sentID = id
            leaveTask?.cancel()
            leaveTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(850))
                if !Task.isCancelled { self?.sentID = nil }
            }
            return
        }
        sentID = id
        leaveTask?.cancel()
        leaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(850))
            if !Task.isCancelled { self?.leave(id) }
        }
    }

    func leave(_ id: UUID) {
        sentID = nil
        // The user opened another card, or writes already.
        guard state.selectedItemID == id, !hasUnsavedUserDraft else { return }
        if presentation == .paths {
            openNextDecision(after: id)
        } else {
            closeDetail()
        }
    }

    /// Back to the thin bar, where the window is now.
    func collapse() {
        if place == .floating && presentationMode.isFluid {
            closeDetail()
            fluid.showStrip(userInitiated: true)
            return
        }
        present(.bar)
    }

    private func saveFrame(_ frame: NSRect) {
        guard frameBeforeTemporaryExpand == nil else { return }
        defaults.set(NSStringFromRect(frame), forKey: Self.frameKey)
    }

    func beginGesture() {
        movingTo = nil
        frameBeforeGesture = hudPanel?.frame
    }

    func finishGesture(_ frame: NSRect) {
        guard let previous = frameBeforeGesture else { return }
        frameBeforeGesture = nil
        if previous.size != frame.size { frameBeforeMaximize = nil }
        // Native drags may cross between displays; constrain custom resizes (and opening/expanding always clamps cleanly to one screen).
        let final = previous.size == frame.size ? frame : clamped(frame)
        guard previous != final else { return }
        // An open card that was moved takes its bar along.
        if let bar = frameBeforeTemporaryExpand {
            frameBeforeTemporaryExpand = clamped(NSRect(x: final.midX - bar.width / 2, y: final.maxY - bar.height, width: bar.width, height: bar.height))
            temporaryFrame = final
            if let frameBeforeTemporaryExpand { defaults.set(NSStringFromRect(frameBeforeTemporaryExpand), forKey: Self.frameKey) }
        }
        if hudPanel?.frame != final { hudPanel?.setFrame(final, display: true) }
        saveFrame(final)
        // A window the user moved is a window the user wants. It comes back after an update.
        wokeItself = false
        if previous.size != final.size, final.height > TickerHUDPresentation.maxBarHeight, !isMaximized {
            layout.sizes[layout.view.rawValue] = final.size
        }
    }

    var activeDisplayFrame: NSRect { currentFrame }

    func resume() {
        frozenItems = nil
        finishEditing()
    }

    func finishEditing() {
        state.isUserEditing = false
    }

    public func presentQuickPost() {
        if let existing = quickPostPanel {
            existing.makeKeyAndOrderFront(nil)
            return
        }

        // The panel grows with the text size, so the form keeps the room it has at 1.0×.
        let text = config.displayScale.metrics.text
        let size = NSSize(width: ceil(512 * text), height: ceil(296 * text))
        let screen = activeScreen() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(
            x: round(visible.midX - size.width / 2),
            y: round(visible.maxY - size.height - 76)
        )

        let panel = TickerQuickPostPanel(
            contentRect: FluidSpatialLayout.clamp(NSRect(origin: origin, size: size), to: visible),
            styleMask: MiniBoxWindowPolicy.panelStyle,
            backing: .buffered,
            defer: false
        )
        panel.title = "Escrever um aviso no Radar"
        MiniBoxWindowShellHost.prepare(panel)
        panel.delegate = self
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
                    title: "Está no Radar",
                    subtitle: text,
                    symbolName: "dot.radiowaves.left.and.right",
                    accent: self.config.accentSwatch.color
                )
            },
            onCancel: { [weak self] in self?.dismissQuickPost() }
        )
        let host = NSHostingView(rootView: MiniBoxScaledRoot(view, store: config.displayScale))
        host.sizingOptions = []
        panel.contentView = host
        MiniBoxWindowPolicy.shared.install(panel, key: "minibox.ticker.post", minimum: CGSize(width: ceil(496 * text), height: ceil(320 * text)))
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

// MARK: - Non-Activating Borderless Panels


private final class TickerHUDPanel: NSPanel {
    // Ordering a nonactivating panel must never borrow another app's keyboard.
    // Only a click inside this Radar can begin a keyboard session.
    private let allowsKeyboard = !TickerInteractionRuntime.isRunningTests
    override var canBecomeKey: Bool {
        guard allowsKeyboard else { return false }
        return isKeyWindow || (NSApp.currentEvent?.window === self && NSApp.currentEvent?.type == .leftMouseDown)
    }
    override var canBecomeMain: Bool { false }

    private var triageController: TickerHUDController? {
        guard isKeyWindow, !(firstResponder is NSTextView), !(firstResponder is NSTextField) else { return nil }
        return delegate as? TickerHUDController
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if mods == .command, key == "z", triageController?.undoArchive() == true { return true }
        if mods == [.command, .shift], key == "a", let controller = triageController {
            controller.toggleAudioWhisper()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        (delegate as? TickerHUDController)?.handsFree.cancelWhisper()
        super.cancelOperation(sender)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let controller = triageController,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
            if let key = event.charactersIgnoringModifiers, controller.presentView(key: key) { return }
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

    /// AppKit may not split this titled panel across monitors stacked one above the other (MiniBoxWindowPlacement).
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        MiniBoxWindowPlacement.constrain(frameRect, in: self) { super.constrainFrameRect(frameRect, to: screen) }
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

// MARK: - Radar glass (R18)

/// Foregrounds are measured on both gradient stops over a white desktop.
/// The Radar glass lives in MiniBoxCore so every window outside the main window can wear it (docs/DESIGN_SYSTEM.md §6.4).
typealias RadarGlass = MiniBoxTheme.VetoGlass

/// Standalone windows still use the opaque Obsidian layers.
struct TickerHUDPalette {
    let accent: Color
    let canvas = MiniBoxTheme.Obsidian.canvas
    let card = MiniBoxTheme.Obsidian.elevated
    let primaryText = RadarGlass.primary
    let secondaryText = RadarGlass.secondary
    let tertiaryText = RadarGlass.tertiary
    let divider = RadarGlass.hairline
    let elevated = MiniBoxTheme.Obsidian.elevated
    let raised = MiniBoxTheme.Obsidian.raised
    /// Hairline between groups and rows.
    let line = Color.white.opacity(0.07)
    /// Hover wash on a calm row or a ghost button.
    let hover = Color.white.opacity(0.05)
    /// Top specular edge of a raised or elevated surface.
    let specular = Color.white.opacity(0.09)

    /// The same colors for charts, KPI tiles and tags.
    var visualStyle: TickerVisualStyle {
        TickerVisualStyle(primaryText: primaryText, secondaryText: secondaryText, tertiaryText: tertiaryText,
                          surface: card, hairline: divider, gridline: divider.opacity(0.75))
    }
}

struct TickerQuickPostView: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var config: TickerConfigStore
    let onPost: (String, String, String, String, TickerPriority, String) -> Void
    let onCancel: () -> Void

    @FocusState private var headlineFocused: Bool

    @State private var headline = ""
    @State private var details = ""
    @State private var source = "Tiago"
    @State private var channel = "general"
    @State private var priority: TickerPriority = .normal
    @State private var linkURL = ""

    private var palette: TickerHUDPalette { .init(accent: config.accentSwatch.color) }

    private var canSubmit: Bool {
        !headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Circle()
                    .fill(palette.accent)
                    .frame(width: 7, height: 7)
                    .shadow(color: palette.accent.opacity(0.55), radius: 3)

                Text("Escrever um aviso no Radar")
                    .font(metrics.font(13, weight: .semibold))
                    .foregroundStyle(palette.primaryText)

                Spacer()

                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))  // fixed: glyph fills a 20 pt button
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(palette.card))
                }
                .buttonStyle(.plain)
                .miniBoxIconLabel(name: "Fechar", shortcut: "Esc", side: .bottom)
            }
            .miniBoxWindowDragHandle()

            // Headline
            // Drawn field, segments and buttons: they grow with the text size like the words (docs/DESIGN_SYSTEM.md §4).
            TextField("Aviso, novidade ou lembrete…", text: $headline)
                .textFieldStyle(.miniBoxField)
                .font(metrics.font(13, design: config.fontStyle.fontDesign))
                .focused($headlineFocused)
                .onSubmit(submitIfValid)

            // Optional Details
            TextField("Contexto ou detalhes (opcional)…", text: $details, axis: .vertical)
                .textFieldStyle(.miniBoxField)
                .font(metrics.font(11.5))
                .lineLimit(2...4)

            // Source, Channel & Priority Row
            HStack(spacing: 8) {
                TextField("Origem", text: $source)
                    .textFieldStyle(.miniBoxField)
                    .font(metrics.font(11.5))
                    .frame(width: 108 * metrics.text)

                HStack(spacing: 3) {
                    Text("#")
                        .font(metrics.font(11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.tertiaryText)
                    TextField("canal", text: $channel)
                        .textFieldStyle(.miniBoxField)
                        .font(metrics.font(11.5, design: .monospaced))
                }
                .frame(width: 112 * metrics.text)

                MiniBoxSegmentedPicker("Prioridade", selection: $priority, options: TickerPriority.allCases) { $0.displayName }
            }

            // Optional Link & Submit Row
            HStack(spacing: 8) {
                TextField("Link https:// (opcional)…", text: $linkURL)
                    .textFieldStyle(.miniBoxField)
                    .font(metrics.font(11.5, design: .monospaced))
                    .onSubmit(submitIfValid)

                Button("Cancelar", action: onCancel)
                    .buttonStyle(.miniBoxSecondary)
                    .keyboardShortcut(.cancelAction)

                // The R18 primary pair, not the coral accent: white on coral is under 4.5:1.
                Button("Publicar") {
                    submitIfValid()
                }
                .buttonStyle(.miniBoxPrimary)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canSubmit)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .miniBoxWindowDragHandle(headerHeight: 44)
        .miniBoxWindowShell(.system)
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
            subtitle: "O Chat está desligado. Ligue nos ajustes do Veto.",
            symbolName: "bolt.horizontal.fill",
            accent: TickerTheme.urgent
        )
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
