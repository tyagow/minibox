import AppKit
import MiniBoxCore
import Observation
import SwiftUI

enum ChatPlace { case main, floating }

/// What one window shows. The conversation itself belongs to the coordinator.
@MainActor @Observable
final class ChatWindowState {
    private static let listKey = "minibox.prism.showsList"

    let place: ChatPlace
    fileprivate(set) var session: PrismCardSession
    /// The floating window sets this when it shows and hides.
    var isOnScreen = false
    /// The main window that holds the view now. It is nil while another page is open.
    @ObservationIgnored weak var host: NSWindow?
    var isVisible: Bool { place == .floating ? isOnScreen : host?.isVisible == true }

    var showsList: Bool {
        didSet { if place == .main { UserDefaults.standard.set(showsList, forKey: Self.listKey) } }
    }
    /// The list over the conversation, in a window that is too narrow for both.
    var isDrawerOpen = false
    var query = ""
    var filter = PrismSessionFilter.all
    /// The row that the arrow keys chose.
    var highlighted: UUID?
    /// True while "buscar nas conversas" hangs over the window.
    var isSearchOpen = false
    /// The turn that a search result opened. The conversation scrolls to it and marks it for a moment.
    var focusTurn: ChatTurnFocus?
    @ObservationIgnored private var searchStorage: ChatSearchModel?
    /// One search per window, so a second open keeps the files it already read.
    var search: ChatSearchModel {
        if let searchStorage { return searchStorage }
        let model = ChatSearchModel()
        searchStorage = model
        return model
    }
    var isArtifactWide = false

    var isPinned = UserDefaults.standard.bool(forKey: PrismCardSession.windowPinDefaultsKey) {
        didSet { UserDefaults.standard.set(isPinned, forKey: PrismCardSession.windowPinDefaultsKey) }
    }

    var showModelSwitcherPopover = false
    @ObservationIgnored var handleModelKey: ((UInt16) -> Bool)?
    var commandFocusTrigger = 0
    /// The dock icon under the pointer, or nil.
    var hoveredTool: String?
    var voiceStartTrigger = 0
    /// Set by the view while it is on screen. Returns true when it was listening and sent what was said.
    var sendDictation: (() -> Bool)?

    init(place: ChatPlace, session: PrismCardSession) {
        self.place = place
        self.session = session
        showsList = place == .main && UserDefaults.standard.object(forKey: Self.listKey) as? Bool ?? true
    }
}

/// A turn to bring into view. The token changes on every jump, also to the same turn.
struct ChatTurnFocus: Equatable {
    let turn: UUID
    let token = UUID()
}

/// Owns every live conversation. The main window and the floating window show the same object, so one conversation
/// never has two copies or two running requests.
@MainActor @Observable
final class ChatCoordinator {
    struct Removed: Identifiable {
        let id: UUID
        let title: String
        fileprivate let record: PrismSessionRecord
        fileprivate let image: Data?
        fileprivate let session: PrismCardSession?
        fileprivate let places: [ChatPlace]
    }

    let main: ChatWindowState
    private(set) var floating: ChatWindowState?
    private(set) var live: [UUID: PrismCardSession] = [:]
    /// The one anonymous conversation. Nothing else keeps it, so it ends with its window or with `endAnonymous`.
    private(set) var anonymous: PrismCardSession?
    /// The last conversation that was deleted, while "Desfazer" is on screen.
    private(set) var removed: Removed?
    /// The window in use when both show one conversation.
    private var leader = ChatPlace.floating
    @ObservationIgnored private var anonymousPlace = ChatPlace.floating

    @ObservationIgnored var speak: ((_ text: String, _ source: String, _ sessionID: UUID?) -> Void)?
    /// Closes the floating window and goes on here with its conversation.
    @ObservationIgnored var moveToMain: (() -> Void)?
    /// An answer came while no window showed its conversation.
    @ObservationIgnored var onAnswerOutOfSight: ((PrismCardSession, ChatPlace) -> Void)?

    private var store: PrismSessionStore { .shared }
    /// Recent folders and the default folder of new chats.
    let folders: PrismWorkspaceStore
    private var windows: [ChatWindowState] { [main, floating].compactMap { $0 } }

    init(folders: PrismWorkspaceStore = .shared) {
        self.folders = folders
        main = ChatWindowState(place: .main, session: Self.blank())
        main.session.startInDefaultFolder(folders)
        bind(main.session)
    }

    static func blank(isEphemeral: Bool = false) -> PrismCardSession {
        PrismCardSession(ingested: IngestedText(text: "", sourceAppName: "Quick Chat", method: "Quick Chat"), isEphemeral: isEphemeral)
    }

    // MARK: - One object for each conversation

    /// The live object, or the saved conversation read once from the disk.
    func session(id: UUID) -> PrismCardSession? {
        if let session = live[id] { return session }
        if anonymous?.sessionID == id { return anonymous }
        guard let saved = store.loadSession(id: id) else { return nil }
        let session = PrismCardSession(record: saved.record, imagePNGData: saved.imagePNGData)
        bind(session)
        return session
    }

    private func bind(_ session: PrismCardSession) {
        if !session.isEphemeral { live[session.sessionID] = session }
        session.onTurnCompleted = { [weak self] in self?.answered($0) }
    }

    /// Conversations that nobody shows stay live only while they work or keep an unsent draft.
    private func sweep() {
        let shown = Set(windows.map(\.session.sessionID))
        live = live.filter { shown.contains($0.key) || $0.value.isRunning || $0.value.isDistillingMemory || $0.value.hasDraft }
    }

    /// Unsent questions that were never saved, so the list can show them.
    func drafts(besides shown: PrismCardSession) -> [PrismCardSession] {
        let saved = Set(store.index.map(\.id))
        return live.values.filter { $0 !== shown && !saved.contains($0.sessionID) && $0.hasDraft }.sorted { $0.createdAt > $1.createdAt }
    }

    private func answered(_ session: PrismCardSession) {
        guard !windows.contains(where: { $0.session === session && $0.isVisible }) else { return }
        let place = windows.first { $0.session === session }?.place ?? .floating
        onAnswerOutOfSight?(session, place)
        sweep()
    }

    // MARK: - Windows

    func show(_ session: PrismCardSession, in window: ChatWindowState) {
        if session.isEphemeral {
            if let old = anonymous, old !== session { end(old) }
            anonymous = session
            anonymousPlace = window.place
        }
        bind(session)
        leader = window.place
        window.isDrawerOpen = false
        window.highlighted = nil
        window.focusTurn = nil
        if window.session !== session { window.session = session }
        sweep()
    }

    @discardableResult
    func open(_ id: UUID, in window: ChatWindowState) -> Bool {
        guard let session = session(id: id) else { return false }
        show(session, in: window)
        return true
    }

    func openFloating(with session: PrismCardSession) -> ChatWindowState {
        let window = floating ?? ChatWindowState(place: .floating, session: session)
        floating = window
        window.isOnScreen = true
        show(session, in: window)
        return window
    }

    /// Stops the request that the window shows, except when the main window shows it too.
    func closeFloating() {
        guard let window = floating else { return }
        floating = nil
        leader = .main
        if window.session !== main.session { window.session.cancel() }
        windowClosed(.floating)
    }

    func windowClosed(_ place: ChatPlace) {
        if let anonymous, anonymousPlace == place {
            if let other = windows.first(where: { $0.place != place && $0.session === anonymous }) { anonymousPlace = other.place }
            else { endAnonymous() }
        }
        sweep()
    }

    /// False when the other window has this conversation in use.
    func isInUse(by window: ChatWindowState) -> Bool {
        guard let floating, floating.isOnScreen, floating.session === main.session else { return true }
        return leader == window.place
    }

    func take(_ window: ChatWindowState) {
        leader = window.place
        window.commandFocusTrigger += 1
    }

    // MARK: - New conversations

    /// Reuses an untouched empty conversation. An unsent draft stays in its own.
    /// A new chat starts in the default folder; a folder asked for here wins over it.
    @discardableResult
    func newChat(in window: ChatWindowState, workspace: String? = nil) -> PrismCardSession {
        if workspace == nil, window.session.isUntouched {
            let session = window.session
            session.setChatMode(.fast)
            if !folders.isDefaultFolder(session.workspacePath) {
                if session.profileOverride?.backend == .piCLI { session.setProfileOverride(nil) }
                if session.workspacePath != nil { session.setWorkspacePath(nil) }
                session.startInDefaultFolder(folders)
            }
            show(session, in: window)
        } else {
            let session = Self.blank()
            if let workspace { session.setWorkspacePath(workspace) } else { session.startInDefaultFolder(folders) }
            show(session, in: window)
        }
        window.commandFocusTrigger += 1
        return window.session
    }

    /// A conversation about a text or an image. The same content opens its saved answer again.
    func conversation(about ingested: IngestedText, instruction: String? = nil, refresh: Bool = false) -> PrismCardSession {
        if instruction == nil, !refresh,
           let cached = store.findCachedSession(sourceText: ingested.text, imagePNGData: ingested.imagePNGData, systemContextID: nil),
           let saved = session(id: cached.id), saved.turns.contains(where: { $0.error == nil && !$0.isInterrupted && !$0.markdown.isEmpty }) {
            saved.loadedFromCache = true
            return saved
        }
        let session = PrismCardSession(ingested: ingested)
        bind(session)
        session.run(tier: .quickSummary, instruction: instruction)
        return session
    }

    func openAnonymous(in window: ChatWindowState) {
        show(anonymous ?? Self.blank(isEphemeral: true), in: window)
        window.commandFocusTrigger += 1
    }

    /// Forgets the anonymous conversation and stops its request. There is no undo.
    func endAnonymous() {
        guard let session = anonymous else { return }
        anonymous = nil
        end(session)
        for window in windows where window.session === session { newChat(in: window) }
    }

    private func end(_ session: PrismCardSession) {
        for turn in session.turns { MiniBoxDesktopCard.close(id: turn.id) }
        session.onTurnCompleted = nil
        session.cancel()
    }

    // MARK: - Delete, undo, pin

    func delete(_ id: UUID) {
        if anonymous?.sessionID == id { return endAnonymous() }
        let session = live.removeValue(forKey: id)
        // Stop the request first. A later stop would save the conversation again.
        if let session { end(session) }
        let saved = store.loadSession(id: id)
        let order = store.sortedIndex.map(\.id)
        let position = order.firstIndex(of: id) ?? 0
        store.deleteSession(id: id)
        let next = order.filter { $0 != id }
        let shown = windows.filter { $0.session.sessionID == id }
        for window in shown {
            let neighbor = next.isEmpty ? nil : next[min(position, next.count - 1)]
            if neighbor.map({ open($0, in: window) }) != true { newChat(in: window) }
        }
        guard let saved else { return }
        removed = Removed(id: id, title: saved.record.title, record: saved.record, image: saved.imagePNGData,
                          session: session, places: shown.map(\.place))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if self?.removed?.id == id { self?.removed = nil }
        }
    }

    func undoDelete() {
        guard let removed else { return }
        self.removed = nil
        store.restoreSession(removed.record, imagePNGData: removed.image)
        if let session = removed.session { bind(session) }
        for window in windows where removed.places.contains(window.place) { open(removed.id, in: window) }
        sweep()
    }

    func togglePin(_ id: UUID) {
        if let session = live[id] { session.toggleSessionPin() } else { store.togglePin(id: id) }
    }
}

extension PrismCardSession {
    var hasDraft: Bool { !commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var hasSource: Bool { hasOriginalSourceText || ingested.hasImage }
    /// Nothing was asked, written or attached.
    var isUntouched: Bool { turns.isEmpty && !hasSource && !hasDraft && !isEphemeral }
}

/// Reads the keys of its own window before AppKit's field editor takes the arrows and Escape.
struct ChatKeyMonitor: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void = { _ in }
    let onKey: (NSEvent) -> Bool

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ probe: Probe, context: Context) {
        probe.onKey = onKey
        probe.onWindow = onWindow
    }

    final class Probe: NSView {
        var onKey: ((NSEvent) -> Bool)?
        var onWindow: ((NSWindow?) -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            onWindow?(window)
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
                return self.onKey?(event) == true ? nil : event
            }
        }
    }
}
