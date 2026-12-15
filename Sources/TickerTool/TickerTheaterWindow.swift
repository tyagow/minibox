import AppKit
import MiniBoxCore
import SwiftUI

/// Adaptive Fullscreen / Theater Stage window for Radar items.
/// Expands from a compact card into a genuine widescreen multi-layer stage:
/// - Visual Mock cards → Figma × Linear Prototype Review Studio (`isStageMode: true`) + welded decision footer
/// - Localhost Prototype cards (e.g. `http://127.0.0.1:8794/`) → Hardened Loopback Stage + decision rail
/// - Rich Data / Ops / Prose cards → `MiniBoxVisualCanvasView(isTheaterMode: true)` 65/35 stage + proof rail + welded decision footer
@MainActor
final class TickerTheaterWindowController: NSObject, NSWindowDelegate {
    static let shared = TickerTheaterWindowController()

    private var window: NSWindow?
    /// The item on stage. The Teatro's own list and ↑ / ↓ switch it in place; the window stays where it is.
    private var navigator: TickerTheaterNavigator?
    private var currentItemID: UUID? { navigator?.itemID }
    private weak var currentController: TickerHUDController?
    private var frameBeforeEdgeToEdge: NSRect?

    /// Call it only through `TickerHUDController.openTheater(_:)`, the one entry point.
    func open(item: TickerItem, controller: TickerHUDController, screen requested: NSScreen? = nil) {
        guard NSApp != nil else { return }
        let screen = requested ?? controller.anchorScreen ?? MiniBoxWindowPolicy.currentScreen
        // The same card is already on stage: bring it forward and keep the depth and the question the user is on.
        if let existing = window, existing.isVisible, Self.keepsStage(showing: currentItemID, through: currentController,
                                                                       opening: item.id, through: controller) {
            // No screen: the stage stays on its monitor. show(_:) keeps the green button and the window whole.
            MiniBoxWindowPolicy.shared.show(existing)
            return
        }
        let navigator = TickerTheaterNavigator(itemID: item.id)
        navigator.onChange = { [weak self, weak controller] id in
            guard let item = controller?.store.items.first(where: { $0.id == id }) else { return }
            self?.window?.title = TickerTheaterWindowController.title(for: item)
        }
        self.navigator = navigator
        currentController = controller
        frameBeforeEdgeToEdge = nil

        let root = TickerTheaterRoot(
            navigator: navigator,
            controller: controller,
            onToggleNativeFullScreen: { [weak self] in
                self?.toggleEdgeToEdgeFill()
            },
            onClose: { [weak self] in
                self?.close()
            }
        )
        .environment(\.miniboxScale, controller.config.displayScale.metrics)
        .environment(\.colorScheme, .dark)

        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = Self.openingSize(in: visible)

        if let existing = window {
            existing.minSize = NSSize(width: min(900, size.width), height: min(600, size.height))
            existing.title = Self.title(for: item)
            if let host = existing.contentView as? NSHostingView<AnyView> {
                host.rootView = AnyView(root)
            } else {
                let host = NSHostingView(rootView: AnyView(root))
                host.sizingOptions = []
                existing.contentView = host
            }
            MiniBoxWindowPolicy.shared.show(existing, on: screen)
            fitDiretor(existing)
            return
        }

        let win = MiniBoxPlacedWindow(contentRect: MiniBoxWindowLayout.centered(size, in: visible),
                           styleMask: MiniBoxWindowPolicy.style, backing: .buffered, defer: false)
        win.title = Self.title(for: item)
        // Clear, so the window glass of the stage view follows Ajustes › Estilo e tema live.
        MiniBoxWindowShellHost.prepare(win)
        win.delegate = self
        let host = NSHostingView(rootView: AnyView(root))
        host.sizingOptions = []
        win.contentView = host
        MiniBoxWindowDragInstaller.install(on: win)
        MiniBoxWindowPolicy.shared.install(win, key: "minibox.ticker.theater.v2", minimum: CGSize(width: 904, height: 600))
        window = win
        MiniBoxWindowPolicy.shared.show(win, on: screen)
        fitDiretor(win)
    }

    /// "Teatro · Agente Exemplo · T3 Code · Projeto Horta": who sent the item and from where (W16Z).
    nonisolated static func title(for item: TickerItem) -> String {
        "Teatro · " + TickerCardOrigin.originLine(for: item).source
    }

    /// Opening again what is already on stage, through the same Radar, changes nothing.
    nonisolated static func keepsStage(showing shown: UUID?, through owner: AnyObject?, opening id: UUID, through controller: AnyObject) -> Bool {
        shown == id && owner === controller
    }

    /// A reopen restores the frame the user left. Below the Diretor's size that frame hides the ROTEIRO rail and
    /// cuts the answer, so the window grows back around its center before it is seen.
    private func fitDiretor(_ win: NSWindow) {
        guard !win.styleMask.contains(.fullScreen), let visible = MiniBoxWindowPlacement.homeOnScreens(for: win.frame) else { return }
        let target = Self.diretorFrame(win.frame, in: visible)
        if target != win.frame { win.setFrame(target, display: true) }
    }

    /// The smallest window where the Diretor shows its rail and its whole answer: 1 104 × 680 pt, or the opening size
    /// on a screen too small for that. A larger saved frame is kept.
    static func diretorMinimum(in visible: NSRect) -> NSSize {
        let opening = openingSize(in: visible)
        return NSSize(width: min(opening.width, MiniBoxWindowLayout.grid(TheaterDirectorType.railFrom + 4)),
                      height: min(opening.height, 680))
    }

    static func diretorFrame(_ saved: NSRect, in visible: NSRect) -> NSRect {
        let floor = diretorMinimum(in: visible)
        let size = NSSize(width: min(visible.width, max(saved.width, floor.width)),
                          height: min(visible.height, max(saved.height, floor.height)))
        guard size != saved.size else { return saved }
        var frame = NSRect(x: saved.midX - size.width / 2, y: saved.midY - size.height / 2, width: size.width, height: size.height)
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - size.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - size.height)
        return frame.integral
    }

    /// A comfortable reading window, never a full-screen slab: at most 1320 × 960 pt, smaller on small screens.
    /// The green button still fills the screen on request.
    static func openingSize(in visible: NSRect) -> NSSize {
        NSSize(width: MiniBoxWindowLayout.grid(min(visible.width * 0.90, 1_320)),
               height: MiniBoxWindowLayout.grid(min(visible.height * 0.88, 960)))
    }

    /// Instant edge-to-edge fill on the current monitor & Space (no macOS Fullscreen Space switch!).
    private func toggleEdgeToEdgeFill() {
        guard let win = window else { return }
        if win.styleMask.contains(.fullScreen) {
            win.toggleFullScreen(nil)
            frameBeforeEdgeToEdge = nil
            return
        }
        let screen = win.screen
            ?? NSScreen.screens.first { $0.frame.contains(NSPoint(x: win.frame.midX, y: win.frame.midY)) }
            ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        if let restored = frameBeforeEdgeToEdge {
            frameBeforeEdgeToEdge = nil
            win.setFrame(MiniBoxWindowPlacement.fit(restored, on: visible), display: true, animate: true)
        } else {
            frameBeforeEdgeToEdge = win.frame
            win.setFrame(visible, display: true, animate: true)
        }
    }

    /// True while the Teatro window is on screen. The main window's Teatro lens never opens it (W16W).
    var isShowing: Bool { window?.isVisible == true }

    func close() {
        guard let win = window else { return }
        frameBeforeEdgeToEdge = nil
        if win.styleMask.contains(.fullScreen) {
            win.toggleFullScreen(nil)
        }
        teardownWindow(win)
    }

    func windowWillClose(_ notification: Notification) {
        if let win = window {
            win.contentView = nil
        }
        frameBeforeEdgeToEdge = nil
        navigator = nil
        currentController = nil
    }

    private func teardownWindow(_ win: NSWindow) {
        win.orderOut(nil)
        win.contentView = nil
        frameBeforeEdgeToEdge = nil
        navigator = nil
        currentController = nil
    }
}

/// The Teatro window's content: the stage of the item the navigator holds. A switch rebuilds only the stage.
struct TickerTheaterRoot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let navigator: TickerTheaterNavigator
    let controller: TickerHUDController
    let onToggleNativeFullScreen: () -> Void
    let onClose: () -> Void

    var body: some View {
        ZStack {
            TickerTheaterStageView(itemID: navigator.itemID, controller: controller,
                                   onToggleNativeFullScreen: onToggleNativeFullScreen, onClose: onClose, navigator: navigator)
                .id(navigator.itemID)
                .transition(TickerTheaterOpening.swap(reduceMotion: reduceMotion))
        }
    }
}

struct TickerTheaterStageView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let itemID: UUID
    @Bindable var controller: TickerHUDController
    let onToggleNativeFullScreen: () -> Void
    let onClose: () -> Void
    /// Where the reading starts. Tests and pictures open a given question.
    var startDepth: TheaterReadingDepth = .gist
    var startQuestion = 0
    /// Which item is on stage. The window's navigator switches it in place; without one the list only shows.
    var navigator: TickerTheaterNavigator?
    /// Set when the stage is the Teatro lens of the main window (W16W); nil in the Teatro window.
    var inWindow: TickerTheaterInWindow?

    @State private var sceneHistory: VisualSceneReframeHistory?
    @State private var compiledKey: String = ""
    @State private var showChatRail: Bool?
    /// Set by the user's own click on the chat button or "Ver conversa", never by a reply arriving.
    @State private var conversationAsked = false
    /// The stage width under "Tudo", so the top bar and the band know whether the side conversation is on screen.
    @State private var canvasWidth: CGFloat = .infinity
    @State private var depth: TheaterReadingDepth = .gist
    @State private var questionIndex = 0
    @State private var chosen: [Int: String] = [:]
    @State private var theaterSend: TheaterSendState = .idle
    @State private var started = false
    /// The reply box rests as one slim line on the Diretor view; it opens on click, while a draft exists, or when a reply arrives.
    @State private var composerOpen = false
    /// The stage's width, so the top bar knows whether the column (ROTEIRO or Itens do Radar) is on screen.
    @State private var stageWidth: CGFloat = 0
    /// "Itens do Radar" in place of ROTEIRO. Nil reads the remembered choice (TickerTheaterMap.openKey).
    @State private var itemsChoice: Bool?
    /// OK on a report without a navigator (pictures and tests).
    @State private var localOK: Date?
    /// The suggested question went to the agent: the cut card stops suggesting it, so a second click cannot repeat it.
    @State private var firstQuestionSent = false

    private static let talkEnd = "theater-talk-end"

    private func isChatRailVisible(for item: TickerItem) -> Bool {
        TickerTheaterConversation.isVisible(userChoice: showChatRail, item: item,
                                            hasLocalTalk: !controller.conversation(item).isEmpty || controller.engine.thinking.contains(item.id))
    }

    /// What is really on screen: under "Tudo" on a narrow window the conversation waits for the user's click.
    private func isConversationShown(_ item: TickerItem) -> Bool {
        guard depth == .all, readsReport(item) else { return isChatRailVisible(for: item) }
        return TheaterOpeningLayout.showsSideConversation(isVisible: isChatRailVisible(for: item), asked: conversationAsked,
                                                          width: canvasWidth)
    }

    private var palette: TickerHUDPalette { .init(accent: controller.config.accentSwatch.color) }
    private var item: TickerItem? {
        controller.store.items.first { $0.id == itemID }
            ?? controller.store.archivedItems.first { $0.id == itemID }
    }

    var body: some View {
        Group {
            if let item {
                stage(for: item)
            } else {
                VStack(spacing: metrics.space(12)) {
                    Text("Este card foi arquivado ou removido.")
                        .font(metrics.font(.headline))
                        .foregroundStyle(palette.secondaryText)
                    Button("Fechar Teatro", action: onClose)
                        .buttonStyle(.miniBoxPrimary)
                        .keyboardShortcut(.defaultAction)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // The one window glass: Vidro, Fosco or Sólido, as chosen in Ajustes › Estilo e tema.
        .tickerTheaterShell(inWindow: inWindow != nil)
        // Esc closes the Teatro only after the large viewer and this card's undo window (TickerEscapeOrder).
        .onExitCommand(perform: onClose)
        .tickerEscapeOrder(controller, onlyItemID: itemID)
        // The Radar's keys: ↑ ↓ (J K) switch the item, E or ⌫ archives, ⌘Z undoes the archive or the OK, Return is OK on a report.
        .tickerTheaterKeys { command in handle(command) }
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { stageWidth = proxy.size.width }
                .onChange(of: proxy.size.width) { _, width in stageWidth = width }
        })
    }

    // MARK: Itens do Radar, OK and Arquivar

    private var itemsOpen: Bool { itemsChoice ?? TickerTheaterMap.isOpen(controller.defaults) }

    private func toggleItems() {
        let open = !itemsOpen
        TickerTheaterMap.setOpen(open, in: controller.defaults)
        withAnimation(MiniBoxTheme.Motion.settle) { itemsChoice = open }
    }

    private func select(_ id: UUID) {
        guard id != itemID else { return }
        navigator?.select(id)
    }

    /// The column that holds ROTEIRO is on screen: the Diretor from 1 100 pt, "Tudo" while its canvas keeps 1 280 pt.
    private func hasColumn(_ item: TickerItem) -> Bool {
        guard readsReport(item) else { return false }
        if depth != .all { return stageWidth >= TheaterDirectorType.railFrom }
        let side = TheaterOpeningLayout.showsSideConversation(isVisible: isChatRailVisible(for: item), asked: conversationAsked,
                                                              width: stageWidth)
        return stageWidth - (side ? TheaterOpeningLayout.sideConversationWidth + 1 : 0) >= 1_280
    }

    private func itemsPanel(_ entries: [TickerTheaterMapEntry]) -> AnyView {
        AnyView(TickerTheaterMapList(entries: entries, currentID: itemID, onSelect: select))
    }

    private func reportBarShown(_ item: TickerItem) -> Bool {
        controller.store.items.contains { $0.id == item.id }
            && TickerTheaterReportActions.applies(to: item, waiting: controller.choiceUndo.pending[item.id] != nil)
    }

    private func acknowledgedAt(_ item: TickerItem) -> Date? { navigator?.acknowledged[item.id] ?? localOK }

    /// "OK, li" waits while the AI's decision dock is on screen with unanswered decisions: only Arquivar shows.
    private func showsOK(_ item: TickerItem) -> Bool {
        let dockOnScreen = readsReport(item) && depth != .all && showsDecisionDock(item)
        return TickerTheaterReportActions.showsOK(decisionsPending: dockOnScreen)
    }

    /// OK marks the item read and moves the stage to the next row; on the last row the stage stays and says so.
    private func ok(_ item: TickerItem) {
        if let navigator {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : MiniBoxTheme.Motion.settle) {
                _ = controller.theaterOK(item, navigator: navigator)
            }
        } else {
            if !item.isRead { controller.store.markRead(id: item.id) }
            localOK = Date()
        }
    }

    /// The Radar's archive. The next item takes the stage with "Próximo · N de M"; with nothing left the stage says
    /// "Tudo lido" and stays, so ⌘Z still brings the item back (W16Z).
    private func archive(_ item: TickerItem) {
        if let navigator {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : MiniBoxTheme.Motion.settle) {
                _ = controller.theaterArchive(item, navigator: navigator)
            }
        } else {
            controller.archiveItem(item)
            onClose()
        }
    }

    private func handle(_ command: TickerTheaterKeys.Command) -> Bool {
        let current = item
        switch command {
        case .next, .previous:
            guard let navigator else { return false }
            return navigator.step(command == .next ? 1 : -1, in: controller.theaterMap(current: itemID))
        case .ok:
            guard let current, !allRead, reportBarShown(current), showsOK(current), acknowledgedAt(current) == nil else { return false }
            ok(current)
            return true
        case .archive:
            guard let current, !allRead, controller.store.items.contains(where: { $0.id == current.id }) else { return false }
            archive(current)
            return true
        case .undoArchive:
            guard let navigator else { return controller.undoArchive() }
            return controller.theaterUndo(navigator: navigator)
        }
    }

    private func stage(for item: TickerItem) -> some View {
        let draft = controller.store.decisions.draft(for: item)
        let localLinks = item.isTrustedForLocalPrototype
            ? MiniBoxLocalPrototypeDetector.extractLinks(
                urlString: item.urlString,
                details: item.details,
                fullContent: item.fullContent
            )
            : []
        let parsedMock = item.visual?.visualMock
        let sandboxMock = parsedMock.flatMap(TickerReadingView.sandboxMock(from:))
        let entries = controller.theaterMap(current: item.id)

        return VStack(spacing: 0) {
            theaterTopBar(for: item, entries: entries)
                .zIndex(20)
                .theaterLayer(TheaterLayer.topBar)
            Rectangle().fill(MiniBoxTheaterGlass.hairline).frame(height: 1)

            Group {
                if allRead {
                    allReadStage
                } else if let parsedSheet = item.interaction?.decisionSheet {
                    decisionSheetTheaterBody(item: item, parsedSheet: parsedSheet, draft: draft)
                } else if let mock = sandboxMock {
                    visualMockTheaterBody(item: item, mock: mock, draft: draft)
                } else if !localLinks.isEmpty {
                    localPrototypeTheaterBody(item: item, links: localLinks)
                } else if depth == .all {
                    livingCanvasTheaterBody(item: item, draft: draft, entries: entries)
                } else {
                    directorTheaterBody(item: item, draft: draft, entries: entries)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) { arrival(item) }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: navigator?.handoff)

            if !allRead { bottomBand(item: item, draft: draft) }
        }
        .onAppear {
            controller.talkTarget = TickerTheaterConversation.repliesToAgent(item) ? .worker : .localAI
            // An agent reply waiting for an answer opens the reply box, the same as one arriving live.
            if TickerTheaterConversation.repliesToAgent(item) { composerOpen = true }
            if !started {
                started = true
                depth = startDepth
                questionIndex = Self.openingQuestion(directorScript(for: item), requested: startQuestion)
            }
        }
        .onChange(of: item.interaction?.threadMessages.count ?? 0) { old, new in
            guard new > old else { return }
            // A reply arrived: show it, and let the reply box answer the agent on a multi-turn card.
            if hasConversationRail(item) { showChatRail = true }
            withAnimation(MiniBoxTheme.Motion.settle) { composerOpen = true }
            if TickerTheaterConversation.repliesToAgent(item) { controller.talkTarget = .worker }
        }
        .task(id: TickerReader.key(item)) {
            compileSceneIfNeeded(for: item)
        }
    }

    /// The answer band, the reply box and, on a report, OK and Arquivar.
    @ViewBuilder private func bottomBand(item: TickerItem, draft: TickerDecisionSession.Draft) -> some View {
        Rectangle().fill(MiniBoxTheaterGlass.hairline).frame(height: 1)
        VStack(spacing: metrics.space(10)) {
            // After an answer the screen says what happened to it, live, until the agent finishes.
            if let answered = TickerTheaterAnswerState.evaluate(item.interaction, sender: item.source) {
                // While the conversation is on screen the band says only where the answer is; the words are in the conversation.
                TickerTheaterAnswerBand(state: answered, sender: item.source, palette: palette,
                                        compact: isConversationShown(item) && hasConversationRail(item),
                                        onOpenConversation: hasConversationRail(item) ? { openConversation() } : nil)
                    .transition(.opacity)
                    .theaterLayer(TheaterLayer.band)
            }
            HStack(alignment: .bottom, spacing: metrics.space(12)) {
                Group {
                    if isComposerSlim(item: item, draft: draft) {
                        slimComposer(item: item, draft: draft)
                    } else {
                        TickerDock(
                            controller: controller,
                            palette: palette,
                            item: item,
                            draft: draft,
                            progressiveHoverComposer: false
                        )
                    }
                }
                .transition(.opacity)
                .theaterLayer(TheaterLayer.composer)
                // A report asks nothing: OK and Arquivar sit where an answer would.
                if reportBarShown(item) {
                    TickerTheaterReportBar(acknowledgedAt: acknowledgedAt(item), showsOK: showsOK(item),
                                           onOK: { ok(item) }, onArchive: { archive(item) })
                        .transition(.opacity)
                }
            }
        }
        .padding(.horizontal, metrics.space(22))
        .padding(.vertical, metrics.space(12))
        .background(MiniBoxTheaterGlass.band)
        .animation(MiniBoxTheme.Motion.settle, value: TickerTheaterAnswerState.evaluate(item.interaction, sender: item.source))
    }

    // MARK: W16Z: origin, brief and the change after Arquivar

    /// The last item left the Radar: the stage says "Tudo lido" in place of the archived item.
    private var allRead: Bool { navigator?.isAllRead == true }

    private var allReadStage: some View {
        VStack(spacing: metrics.space(18)) {
            TickerAllReadView()
            HStack(spacing: metrics.space(12)) {
                Button {
                    if let navigator { _ = controller.theaterUndo(navigator: navigator) }
                } label: {
                    Label("Desfazer (⌘Z)", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.miniBoxSecondary)
                .help("Traz de volta o último item arquivado")
                Button(inWindow?.backName ?? "Fechar o Teatro", action: onClose)
                    .buttonStyle(.miniBoxPrimary)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
        .theaterLayer(TheaterLayer.stage)
    }

    /// "Próximo · 2 de 5 · de Agente Exemplo" on the stage's top edge for a moment after Arquivar or OK.
    @ViewBuilder private func arrival(_ item: TickerItem) -> some View {
        if let handoff = navigator?.handoff, handoff.arrivalID == item.id {
            TickerArchiveArrivalLabel(text: handoff.label)
                .padding(.top, metrics.space(8))
                .transition(.opacity)
                .theaterLayer(TheaterLayer.arrival)
        }
    }

    /// Who sent the item, its title and the W16X 60-word brief: the first thing on stage.
    private func briefBlock(_ item: TickerItem) -> some View {
        TickerTheaterBriefBlock(item: item, opening: controller.theaterOpening(item))
    }

    /// The bodies that show the conversation in a side rail. Decision sheets and local prototypes keep it in their own column.
    private func hasConversationRail(_ item: TickerItem) -> Bool {
        item.interaction?.decisionSheet == nil && !usesLocalPrototype(item)
    }

    private func usesLocalPrototype(_ item: TickerItem) -> Bool {
        item.isTrustedForLocalPrototype && !MiniBoxLocalPrototypeDetector.extractLinks(
            urlString: item.urlString, details: item.details, fullContent: item.fullContent).isEmpty
    }

    /// The Diretor and "Tudo" read a report; a decision sheet, a visual mock or a local prototype has its own stage.
    private func readsReport(_ item: TickerItem) -> Bool {
        item.interaction?.decisionSheet == nil
            && item.visual?.visualMock.flatMap(TickerReadingView.sandboxMock(from:)) == nil
            && !usesLocalPrototype(item)
    }

    /// The brief above the stage already says "Nada para fazer.", so a first question that only answers
    /// "Este relatório não pede nada a você." is skipped: the Roteiro opens on "O que aconteceu?".
    nonisolated static func openingQuestion(_ script: TheaterDirectorScript, requested: Int) -> Int {
        guard requested == 0, script.questions.count > 1, script.questions[0].kind == .decide,
              script.decisions.isEmpty else { return requested }
        return 1
    }

    private func directorScript(for item: TickerItem) -> TheaterDirectorScript {
        let body = item.reportBody.isEmpty ? item.text : item.reportBody
        let base = TheaterDirectorScript.build(title: controller.engine.cleanLayer1Title(for: item, followsThread: false), body: body)
        return controller.reader.director(item).map { base.applying($0, source: body) } ?? base
    }

    /// The AI's decision dock shows for a report's own questions, until they are answered.
    private func showsDecisionDock(_ item: TickerItem) -> Bool {
        !directorScript(for: item).decisions.isEmpty && !TickerTheaterDock.hasOwnAnswers(item)
            && TickerTheaterAnswerState.evaluate(item.interaction, sender: item.source) == nil
    }

    private func waiting(_ item: TickerItem, _ kind: String) -> TickerPendingChoice? {
        controller.choiceUndo.pending[item.id].flatMap { $0.actionID == kind ? $0 : nil }
    }

    private func directorTheaterBody(item: TickerItem, draft: TickerDecisionSession.Draft,
                                     entries: [TickerTheaterMapEntry]) -> some View {
        let script = directorScript(for: item)
        let dockWaiting = waiting(item, TickerTheaterWords.decisions)
        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                TickerTheaterDirectorView(
                    script: script,
                    depth: depth,
                    index: $questionIndex,
                    isDirecting: controller.reader.isDirecting(item),
                    conversation: isChatRailVisible(for: item) ? AnyView(conversationCard(item: item)) : nil,
                    onSeeAll: { depth = .all },
                    onAskAgent: { text in
                        send(text, label: TheaterDirectorScript.Cut.askLabel, kind: TickerTheaterWords.firstQuestion, about: item) {
                            firstQuestionSent = true
                        }
                    },
                    sendState: theaterSend,
                    itemsPanel: itemsOpen && entries.count > 1 ? itemsPanel(entries) : nil,
                    firstQuestionWaiting: waiting(item, TickerTheaterWords.firstQuestion),
                    suggestsQuestion: TickerTheaterDock.suggestsFirstQuestion(item, decisionDock: showsDecisionDock(item),
                                                                             alreadySent: firstQuestionSent),
                    onUndo: { controller.choiceUndo.cancel(item.id) },
                    lead: AnyView(TickerTheaterStageHeader(item: item, title: controller.theaterOpening(item).title)),
                    brief: AnyView(TickerReadingBriefView(brief: controller.theaterOpening(item).brief).theaterLayer(TheaterLayer.brief))
                )
                if let dockWaiting {
                    // The click on the dock's send: "Enviando… Desfazer" in the dock's place, Esc cancels it.
                    TickerUndoChoiceBar(choice: dockWaiting, large: true) { controller.choiceUndo.cancel(item.id) }
                        .padding(.horizontal, metrics.space(22))
                        .padding(.bottom, metrics.space(16))
                        .transition(.opacity)
                        .theaterLayer(TheaterLayer.dock)
                } else if showsDecisionDock(item) {
                    TickerTheaterDecisionDock(decisions: script.decisions, sender: item.source, canSend: item.canReachSender,
                                              chosen: $chosen, sendState: theaterSend) { text in
                        let label = script.decisions.compactMap { chosen[$0.id] }.joined(separator: " · ")
                        send(text, label: label, kind: TickerTheaterWords.decisions, about: item) { chosen = [:] }
                    }
                    .padding(.horizontal, metrics.space(22))
                    .padding(.bottom, metrics.space(16))
                    .transition(.opacity)
                    .theaterLayer(TheaterLayer.dock)
                }
            }
        }
        .task(id: TickerReader.reportKey(item)) { await controller.reader.direct(item) }
    }

    private func isComposerSlim(item: TickerItem, draft: TickerDecisionSession.Draft) -> Bool {
        let director = readsReport(item) && depth != .all
        // A choice in its undo window is busy too: the dock that shows it never folds away.
        let waitsInDock = controller.choiceUndo.pending[item.id].map { !$0.actionID.hasPrefix("theater.") } ?? false
        let busy = !draft.inputText.isEmpty || draft.pendingInputActionID != nil || draft.preparedActionID != nil
            || draft.isSendingRemote || controller.decisionVoice.state.isListening || controller.sentID == item.id || waitsInDock
        return TheaterComposer.isSlim(isDirector: director, decisionsInDock: showsDecisionDock(item),
                                      canAnswer: item.isAnswerablePendingInteraction, isOpen: composerOpen, isBusy: busy)
    }

    /// One line in place of the reply box. A click opens the full box with the cursor in the field.
    private func slimComposer(item: TickerItem, draft: TickerDecisionSession.Draft) -> some View {
        Button {
            draft.focusedField = .note
            withAnimation(MiniBoxTheme.Motion.settle) { composerOpen = true }
        } label: {
            HStack(spacing: metrics.space(10)) {
                Image(systemName: "text.bubble").font(metrics.iconFont(14, weight: .semibold))
                    .foregroundStyle(palette.tertiaryText)
                Text(TheaterComposer.prompt(sender: item.source, canReachSender: item.canReachSender))
                    .font(metrics.font(14)).foregroundStyle(palette.tertiaryText).lineLimit(1)
                Spacer(minLength: metrics.space(8))
                Text("Escrever").font(metrics.font(13, weight: .semibold)).foregroundStyle(palette.secondaryText)
            }
            .padding(.horizontal, metrics.space(14))
            .frame(height: metrics.controlHeight(36))
            .background(Capsule().fill(Color.white.opacity(0.05)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Abrir a caixa de resposta")
    }

    /// A stage button is the user's click. It waits 4 s in the Radar's undo window ("Enviando… Desfazer", Esc
    /// cancels), then sends once; the answer band takes over with the receipt. `onSent` runs only after a saved send.
    @discardableResult
    private func send(_ text: String, label: String, kind: String, about item: TickerItem,
                      onSent: (() -> Void)? = nil) -> Bool {
        guard item.canReachSender, theaterSend != .sending else { return false }
        theaterSend = .idle
        return controller.scheduleWords(text, label: label, actionID: kind, about: item) { saved in
            theaterSend = saved ? .idle : .failed("Tente de novo.")
            if saved { onSent?() }
        }
    }

    /// Puts words in the reply box addressed to the agent. Sending stays the user's click.
    private func reply(_ text: String, to item: TickerItem, draft: TickerDecisionSession.Draft) {
        draft.inputText = text
        if item.canReachSender { controller.talkTarget = .worker }
    }

    /// In the main window a narrow stage lays its top bar on two rows (W16W): where the card is and the lenses, then the
    /// map and the stage tools. Still one bar above the stage; the Teatro window keeps its one row.
    private var barOnTwoRows: Bool {
        guard let inWindow else { return false }
        return inWindow.width / max(1, metrics.text) < TickerTheaterInWindow.oneRowFrom
    }

    private func theaterTopBar(for item: TickerItem, entries: [TickerTheaterMapEntry]) -> some View {
        Group {
            if barOnTwoRows {
                VStack(spacing: metrics.space(4)) {
                    HStack(spacing: metrics.space(10)) {
                        barLead(item)
                        Spacer(minLength: 0)
                        barEnd
                    }
                    .frame(height: metrics.controlHeight(40))
                    HStack(spacing: metrics.space(10)) {
                        barDots(item, entries: entries, limit: 5)
                        Spacer(minLength: 0)
                        barTools(item, entries: entries)
                    }
                    .frame(height: metrics.controlHeight(36))
                }
                .padding(.vertical, metrics.space(4))
            } else {
                HStack(spacing: metrics.space(10)) {
                    barLead(item)
                    barDots(item, entries: entries, limit: TickerTheaterMap.maxDots)
                    Spacer(minLength: 0)
                    barTools(item, entries: entries)
                    barEnd
                }
                .frame(height: metrics.controlHeight(44))
            }
        }
        .padding(.horizontal, metrics.space(16))
        .background(MiniBoxTheaterGlass.band)
        .tickerTheaterDragHandle(inWindow: inWindow != nil)
    }

    /// Where the card is: the window controls' place (or, in the main window, the way back), its state, sender and age.
    @ViewBuilder private func barLead(_ item: TickerItem) -> some View {
        if let inWindow {
            // In the main window: back to the lens the Teatro came from (Esc), where the window controls would be.
            MiniBoxBarButton(icon: "chevron.backward", inWindow.backName, keycap: "Esc", tooltipAlignment: .bottomLeading,
                             action: onClose)
        } else {
            // Clear space for native macOS traffic lights in fullSizeContentView titlebar.
            Color.clear.frame(width: 66, height: 1)
        }
        Circle()
            .fill(allRead ? RadarGlass.metric : item.hasPendingInteraction ? TickerTheme.radar : MiniBoxTheme.signalGreen)
            .frame(width: 8, height: 8)
        if allRead {
            Text("Teatro · " + TickerArchiveHandoff.allReadTitle).lineLimit(1)
                .font(metrics.font(13, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
        } else {
            // W16Z: who sent it, from where and when, the same line as the Foco cards; shorter forms on a narrow bar.
            HStack(spacing: metrics.space(5)) {
                Text("Teatro ·").font(metrics.font(13, weight: .semibold)).foregroundStyle(palette.secondaryText)
                    .fixedSize()
                TickerCardOriginView(item: item, size: 13, color: palette.secondaryText)
            }
            .layoutPriority(-1)
            .theaterLayer(TheaterLayer.barOrigin)
        }
    }

    /// "Itens do Radar" collapsed to dots, whenever the list is not open in the column.
    @ViewBuilder private func barDots(_ item: TickerItem, entries: [TickerTheaterMapEntry], limit: Int) -> some View {
        if entries.count > 1, !(itemsOpen && hasColumn(item)) {
            TickerTheaterMapDots(entries: entries, currentID: item.id, onSelect: select, limit: limit)
        }
    }

    @ViewBuilder private func barTools(_ item: TickerItem, entries: [TickerTheaterMapEntry]) -> some View {
        // "Tudo lido": nothing on stage to read, hear or answer; only the window's own controls stay.
        if !allRead { stageTools(item, entries: entries) }
        if inWindow == nil {
            MiniBoxBarButton(icon: "arrow.up.left.and.arrow.down.right", "Alternar tela cheia",
                             keycap: "⌘⇧F", action: onToggleNativeFullScreen)
                .keyboardShortcut("f", modifiers: [.command, .shift])
        }
        // A report has its Arquivar beside OK, at the bottom: one place for it.
        if !allRead, controller.store.items.contains(where: { $0.id == item.id }), !reportBarShown(item) {
            MiniBoxBarButton(icon: "archivebox", "Arquivar e passar ao próximo", keycap: "E") { archive(item) }
        }
    }

    @ViewBuilder private func stageTools(_ item: TickerItem, entries: [TickerTheaterMapEntry]) -> some View {
        if entries.count > 1, hasColumn(item) {
            MiniBoxBarButton(icon: "list.bullet.rectangle", itemsOpen ? "Mostrar o roteiro (↑ ↓ trocam o item)" : "Itens do Radar (↑ ↓)",
                             color: RadarGlass.amber, isOn: itemsOpen, action: toggleItems)
        }
        if readsReport(item) {
            depthControl
            speakButton(for: item)
        }
        if hasConversationRail(item) {
            let chatOpen = isConversationShown(item)
            MiniBoxBarButton(icon: "bubble.left.and.bubble.right", chatOpen ? "Recolher chat com IA" : "Abrir chat com IA",
                             color: MiniBoxTheme.signalGreen, isOn: chatOpen) {
                if chatOpen { showChatRail = false } else { openConversation() }
            }
        }
    }

    @ViewBuilder private var barEnd: some View {
        if let inWindow {
            // The Radar's lenses close the bar: one bar above the stage, and Teatro is the lens shown as chosen.
            inWindow.lenses.tickerRadarFrame("lens")
        } else {
            MiniBoxBarButton(icon: "xmark", "Fechar o Teatro", keycap: "Esc", action: onClose)
        }
    }

    private func decisionSheetTheaterBody(
        item: TickerItem,
        parsedSheet: TickerParsedDecisionSheet,
        draft: TickerDecisionSession.Draft
    ) -> some View {
        let sheet = TickerReadingView.decisionSheet(from: parsedSheet)
        let canAnswer = item.isAnswerablePendingInteraction
        return GeometryReader { proxy in
            let wide = proxy.size.width >= 960
            if wide {
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: metrics.space(18)) {
                            briefBlock(item)
                            MiniBoxDecisionSheetView(
                                sheet: sheet,
                                answers: TickerReadingView.decisionAnswersBinding(for: draft),
                                isTheaterMode: true,
                                accent: controller.config.accentSwatch.color
                            )
                            .disabled(!canAnswer)
                            .opacity(canAnswer ? 1.0 : 0.85)
                        }
                        .padding(metrics.space(22))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Rectangle().fill(MiniBoxTheaterGlass.hairline).frame(width: 1)

                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: metrics.space(16)) {
                                TickerReadingView(
                                    item: item,
                                    controller: controller,
                                    palette: palette,
                                    scrollProxy: proxy,
                                    suppressDecisionSheet: true,
                                    calmAntiSlop: false
                                )
                                TickerConversationView(controller: controller, palette: palette, item: item)
                                    .id(Self.talkEnd)
                            }
                            .padding(metrics.space(20))
                        }
                        .task(id: controller.talkSize(item)) {
                            guard controller.talkSize(item) > 0 else { return }
                            try? await Task.sleep(for: .milliseconds(70))
                            guard !Task.isCancelled else { return }
                            proxy.scrollTo(Self.talkEnd, anchor: .bottom)
                        }
                    }
                    .frame(width: max(340, (proxy.size.width * 0.35).rounded()))
                    .background(MiniBoxTheaterGlass.card)
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: metrics.space(18)) {
                            briefBlock(item)
                            MiniBoxDecisionSheetView(
                                sheet: sheet,
                                answers: TickerReadingView.decisionAnswersBinding(for: draft),
                                isTheaterMode: true,
                                accent: controller.config.accentSwatch.color
                            )
                            .disabled(!canAnswer)
                            .opacity(canAnswer ? 1.0 : 0.85)
                            TickerReadingView(
                                item: item,
                                controller: controller,
                                palette: palette,
                                scrollProxy: proxy,
                                suppressDecisionSheet: true,
                                calmAntiSlop: false
                            )
                            TickerConversationView(controller: controller, palette: palette, item: item)
                                .id(Self.talkEnd)
                        }
                        .padding(metrics.space(20))
                    }
                    .task(id: controller.talkSize(item)) {
                        guard controller.talkSize(item) > 0 else { return }
                        try? await Task.sleep(for: .milliseconds(70))
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(Self.talkEnd, anchor: .bottom)
                    }
                }
            }
        }
    }

    /// The card's conversation beside the stage ("Tudo", visual reviews): the user's answers, the agent's replies
    /// and the private AI, newest at the bottom.
    private func conversationRail(item: TickerItem) -> some View {
        Group {
            Rectangle().fill(MiniBoxTheaterGlass.hairline).frame(width: 1)
            conversationPanel(item: item)
                .frame(width: TheaterOpeningLayout.sideConversationWidth)
                .background(MiniBoxTheaterGlass.card)
                .theaterLayer(TheaterLayer.sideConversation)
        }
    }

    /// The same conversation as a card in the Diretor's left column, under the five questions.
    private func conversationCard(item: TickerItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous)
        return conversationPanel(item: item)
            .background(shape.fill(MiniBoxTheaterGlass.card))
            .clipShape(shape)
            .overlay(shape.strokeBorder(MiniBoxTheaterGlass.rim, lineWidth: 1))
    }

    private func conversationPanel(item: TickerItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: metrics.space(8)) {
                Image(systemName: "sparkles")
                    .font(metrics.iconFont(12, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.signalGreen)
                Text("Conversa sobre este card")
                    .font(metrics.font(12.5, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                Spacer(minLength: 0)
                if controller.conversation(item).isEmpty && !controller.engine.thinking.contains(item.id) {
                    MiniBoxBarButton(icon: "xmark", "Recolher chat com IA") {
                        showChatRail = false
                    }
                }
            }
            .padding(.horizontal, metrics.space(16))
            .frame(height: metrics.controlHeight(38))
            .background(MiniBoxTheaterGlass.band)

            Rectangle().fill(MiniBoxTheaterGlass.hairline).frame(height: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: metrics.space(14)) {
                        if controller.conversation(item).isEmpty && !controller.engine.thinking.contains(item.id) {
                            Text("Escreva abaixo para falar com sua IA ou responder a \(item.source). Suas respostas e as do agente aparecem aqui.")
                                .font(metrics.font(.callout))
                                .foregroundStyle(palette.tertiaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        TickerConversationView(controller: controller, palette: palette, item: item)
                            .id(Self.talkEnd)
                    }
                    .padding(metrics.space(16))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .task(id: TickerTheaterConversation.key(item, talkSize: controller.talkSize(item))) {
                    guard TickerTheaterConversation.key(item, talkSize: controller.talkSize(item)) > 0 else { return }
                    try? await Task.sleep(for: .milliseconds(70))
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(Self.talkEnd, anchor: .bottom)
                }
            }
        }
    }

    /// The user asked for the conversation: it opens even where it would only open by itself on a wide window.
    private func openConversation() {
        showChatRail = true
        conversationAsked = true
    }

    /// 10 s, 2 min or the whole report.
    private var depthControl: some View {
        HStack(spacing: 2) {
            ForEach(TheaterReadingDepth.allCases) { choice in
                Button {
                    withAnimation(MiniBoxTheme.Motion.settle) { depth = choice }
                } label: {
                    Text(choice.label)
                        .font(metrics.font(13, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(depth == choice ? palette.primaryText : palette.tertiaryText)
                        .padding(.horizontal, metrics.space(12))
                        .frame(minHeight: metrics.controlHeight(28))
                        .background(Capsule().fill(depth == choice ? Color.white.opacity(0.14) : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(depth == choice ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.white.opacity(0.05)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    }

    /// Reads the current answer's caption with the voice chosen in Ajustes › Voz, the same voice as "Ouvir resumo".
    /// When it cannot read, a toast says why; the Mac's robotic voice never stands in.
    private func speakButton(for item: TickerItem) -> some View {
        let speaking = MiniBoxVoice.shared.isSpeaking
        return MiniBoxBarButton(icon: speaking ? "speaker.slash" : "speaker.wave.2", speaking ? "Parar a leitura" : TheaterSpeech.help) {
            if speaking { MiniBoxVoice.shared.stop(); return }
            let script = directorScript(for: item)
            let question = script.questions[min(max(0, questionIndex), script.questions.count - 1)]
            let text = question.caption.isEmpty ? question.answer : question.caption
            Task {
                if case .failed(let reason) = await MiniBoxVoice.shared.speak(text: text, language: "pt-BR") {
                    let toast = TheaterSpeech.failureToast(reason)
                    ToastHUD.shared.show(title: toast.title, subtitle: toast.subtitle,
                                         symbolName: "speaker.slash", accent: MiniBoxTheme.signalAmber)
                }
            }
        }
    }

    private func visualMockTheaterBody(
        item: TickerItem,
        mock: MiniBoxVisualMock,
        draft: TickerDecisionSession.Draft
    ) -> some View {
        let selectedBinding = Binding<String>(
            get: { draft.selectedVisualVariantID ?? mock.variants.first?.id ?? "" },
            set: { draft.selectedVisualVariantID = $0 }
        )
        let pinsBinding = TickerReadingView.pinsBinding(for: draft, mock: mock)
        let chatVisible = isChatRailVisible(for: item)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: metrics.space(10)) {
                // W16Z: who sent it and the brief in two lines; the picture keeps the room.
                TickerTheaterBriefStrip(item: item, opening: controller.theaterOpening(item))
                    .padding(.horizontal, metrics.space(22))
                    .padding(.top, metrics.space(12))
                MiniBoxVisualMockReviewView(
                    mock: mock,
                    selectedVariantID: selectedBinding,
                    pins: pinsBinding,
                    isStageMode: true,
                    onToggleTheater: nil
                )
                .padding(.horizontal, metrics.space(18))
                .padding(.bottom, metrics.space(14))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if chatVisible { conversationRail(item: item) }
        }
    }

    private func localPrototypeTheaterBody(
        item: TickerItem,
        links: [MiniBoxLocalPrototypeLink]
    ) -> some View {
        HStack(spacing: 0) {
            MiniBoxLocalPrototypeStageView(
                links: links,
                onOpenExternal: { NSWorkspace.shared.open($0) },
                onToggleTheater: nil
            )
            .padding(metrics.space(16))
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle().fill(MiniBoxTheaterGlass.hairline).frame(width: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: metrics.space(14)) {
                        briefBlock(item)
                        TickerReadingView(
                            item: item,
                            controller: controller,
                            palette: palette,
                            scrollProxy: proxy,
                            suppressDetachedLens: .localPrototype,
                            calmAntiSlop: true
                        )
                        TickerConversationView(controller: controller, palette: palette, item: item)
                            .id(Self.talkEnd)
                    }
                    .padding(metrics.space(18))
                }
                .task(id: controller.talkSize(item)) {
                    guard controller.talkSize(item) > 0 else { return }
                    try? await Task.sleep(for: .milliseconds(70))
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(Self.talkEnd, anchor: .bottom)
                }
            }
            .frame(width: 390)
            .background(MiniBoxTheaterGlass.card)
        }
    }

    private func livingCanvasTheaterBody(
        item: TickerItem,
        draft: TickerDecisionSession.Draft,
        entries: [TickerTheaterMapEntry]
    ) -> some View {
        let current = sceneHistory?.current ?? VisualSceneCompiler.compileTier0(
            title: controller.engine.cleanLayer1Title(for: item, followsThread: false),
            body: combinedBody(for: item)
        )
        // "Tudo": the whole report fills the first screen. The five questions stay at the left so the
        // place in the story is never lost; the conversation sits at the right, never below the fold.
        return GeometryReader { whole in
        let sideConversation = TheaterOpeningLayout.showsSideConversation(
            isVisible: isChatRailVisible(for: item), asked: conversationAsked, width: whole.size.width)
        HStack(spacing: 0) {
            GeometryReader { viewport in
                HStack(alignment: .top, spacing: 0) {
                    if viewport.size.width >= 1_280 {
                        Group {
                            if itemsOpen, entries.count > 1 {
                                itemsPanel(entries)
                                    .padding(.leading, metrics.space(22)).padding(.vertical, metrics.space(22))
                            } else {
                                ScrollView(.vertical) {
                                    DirectorRail(script: directorScript(for: item), index: questionIndex, visited: [], isDirecting: false) { i in
                                        questionIndex = i
                                        withAnimation(MiniBoxTheme.Motion.settle) { depth = .deep }
                                    }
                                    .padding(.leading, metrics.space(22)).padding(.vertical, metrics.space(22))
                                }
                            }
                        }
                        .frame(width: TheaterDirectorType.railWidth(viewport.size.width) * 0.9)
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: metrics.space(18)) {
                            MiniBoxVisualCanvasView(
                                spec: current.spec,
                                document: current.document,
                                activeLens: current.activeLens,
                                canUndoReframe: sceneHistory?.canUndo == true,
                                isTheaterMode: true,
                                accent: controller.config.accentSwatch.color,
                                onSelectLens: { lens in
                                    var history = sceneHistory ?? VisualSceneReframeHistory(current: current)
                                    history.selectLens(lens)
                                    sceneHistory = history
                                },
                                onUndoReframe: {
                                    var history = sceneHistory ?? VisualSceneReframeHistory(current: current)
                                    _ = history.undo()
                                    sceneHistory = history
                                },
                                onToggleTheater: nil,
                                onAskFollowUp: { excerpt in
                                    let prefix = draft.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                                    let quote = "Sobre este trecho: \"\(excerpt)\" — "
                                    draft.inputText = prefix.isEmpty ? quote : (prefix + "\n" + quote)
                                }
                            )
                            .environment(\.miniboxCanvasAnswer, controller.visualCanvasAnswer(for: item, draft: draft, animation: MiniBoxTheme.Motion.settle))
                            .frame(height: max(0, viewport.size.height))
                            Group {
                                if item.visual != nil || item.interaction?.blocks.contains(where: { !$0.isInput }) == true {
                                    TickerDynamicCardView(item: item, style: palette.visualStyle, store: controller.store, section: .evidenceOnly)
                                        .padding(.horizontal, metrics.space(6))
                                }
                                if item.interaction?.blocks.contains(where: \.isInput) == true {
                                    TickerDynamicCardView(item: item, style: palette.visualStyle, store: controller.store, section: .inputsOnly)
                                        .padding(.horizontal, metrics.space(6))
                                }
                            }
                            .padding(.horizontal, metrics.space(18))
                            .frame(maxWidth: MiniBoxTheaterType.maxStageWidth, alignment: .leading)
                            .frame(maxWidth: .infinity)
                        }
                        .padding(.bottom, metrics.space(18))
                    }
                }
            }
            if sideConversation { conversationRail(item: item) }
        }
        .onAppear { canvasWidth = whole.size.width }
        .onChange(of: whole.size.width) { _, width in canvasWidth = width }
        }
    }

    private func combinedBody(for item: TickerItem) -> String {
        [item.details, item.fullContent]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    private func compileSceneIfNeeded(for item: TickerItem) {
        let key = TickerReader.key(item)
        guard compiledKey != key else { return }
        compiledKey = key
        let title = controller.engine.cleanLayer1Title(for: item, followsThread: false)
        let body = combinedBody(for: item)
        let initial = VisualSceneCompiler.compileTier0(title: title, body: body)
        sceneHistory = VisualSceneReframeHistory(current: initial)
    }
}
