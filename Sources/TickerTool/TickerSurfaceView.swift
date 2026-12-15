import AppKit
import MiniBoxCore
import SwiftUI

struct TickerSurfaceView: View {
    @Bindable var controller: TickerHUDController
    /// The Radar inside the main window shows and hides the floating one.
    var floatingRadar: TickerHUDController?

    var body: some View {
        let surface = TickerSurfaceContent(controller: controller, floatingRadar: floatingRadar)
            .miniBoxPinch(store: controller.config.displayScale)
            .miniBoxDisplay(store: controller.config.displayScale, editing: controller.state.isUserEditing,
                            showsToast: controller.place == .floating)
        // The floating Radar wears the Radar glass, never a solid Obsidian page. Inside the main window the
        // main window's own glass shell is already behind it.
        if controller.place == .floating { surface.miniBoxWindowShell() } else { surface }
    }
}

/// The Radar chrome. One design in two sizes: the main window and the detached window share the rail, the panes,
/// the composer and the empty state. Only the detached window adds a slim header with its window controls.
enum TickerRadarChrome {
    static let floatingHeaderHeight: CGFloat = 44
    static let hairline: CGFloat = 1

    @MainActor static func backButton(_ controller: TickerHUDController) -> MiniBoxBarButton {
        let deck = controller.layout.view == .focus
        return MiniBoxBarButton(icon: "chevron.backward", deck ? "Voltar ao Foco" : "Voltar à lista", tooltipAlignment: .bottomLeading) {
            if controller.layout.view == .paths { controller.present(.list) }
            else { controller.closeDetail() }
        }
    }

    /// The lenses of the segment, in the order of their number keys: what each shows on hover and its key.
    static var lenses: [(mode: TickerHUDPresentation, name: String, shortcut: String)] {
        TickerHUDPresentation.radarModes.enumerated().map { index, mode in (mode, mode.title + " · " + mode.question, String(index + 1)) }
    }

    /// The one empty-state text of every Radar view, in both hosts.
    static func emptyTitle(filtered: Bool) -> String { filtered ? "Nada com este filtro" : "Nada novo" }

    static func compactStatus(_ count: Int) -> String {
        count == 0 ? "✓" : count == 1 ? "1 precisa" : "\(count) precisam"
    }

    /// The main window's glass bar names the place, so its Radar starts with content. The detached window keeps one
    /// slim header for its window controls; the tools live in the same rail as in the main window.
    static func chromeAboveFirstCard(_ metrics: MiniBoxScaleMetrics, floating: Bool) -> CGFloat {
        floating ? metrics.controlHeight(floatingHeaderHeight) + hairline : 0
    }

    /// The gaps between the rail's tool icons, widest first (W16R). The rail takes the widest that fits its height; the
    /// closer steps keep the same proportions, so a short window shows the same icons, only nearer to each other.
    static func railGaps(_ metrics: MiniBoxScaleMetrics, floating: Bool) -> (regular: CGFloat, closer: CGFloat, tightest: CGFloat) {
        let regular = metrics.space(floating ? 5 : 9)
        return (regular, (regular * 0.5).rounded(), (regular * 0.2).rounded())
    }

    /// The rail's width. The detached window uses the compact size of the same rail.
    static func railWidth(_ metrics: MiniBoxScaleMetrics, floating: Bool, collapsed: Bool) -> CGFloat {
        floating ? metrics.space(collapsed ? 34 : 48) : metrics.space(collapsed ? 38 : 64)
    }
}

/// The frame around every view: the bar, the status, the tools, the view icons and an open message.
private struct TickerSurfaceContent: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var controller: TickerHUDController
    let floatingRadar: TickerHUDController?
    @State private var showArchive = false
    @State private var showSources = false
    @State private var showOptions = false
    @State private var restoreFailed = false
    @State private var host = TickerHostWindowBox()
    @Namespace private var readingSpace
    @Namespace private var lensSpace
    @State private var compactList = false
    /// The width of the rail's two tool columns while they are shown; 0 with one column (W16R).
    @State private var railColumnsWidth: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.miniboxIsGlassShell) private var isGlass
    @FocusState private var commandFocused: Bool
    private let engine = TickerAILayerEngine.shared

    private var palette: TickerHUDPalette { .init(accent: controller.config.accentSwatch.color) }
    /// Only the window chrome depends on the host: header, resize handles, Barra, corners. Everything inside is shared.
    private var floating: Bool { controller.place == .floating }
    private var state: MiniBoxSurfaceState { controller.state }
    private var store: TickerStore { controller.store }
    private var reader: TickerReader { controller.reader }
    private var items: [TickerItem] { controller.displayItems }
    private var selected: TickerItem? {
        items.first { $0.id == state.selectedItemID }
            ?? (controller.browsing
                ? (store.items.first { $0.id == state.selectedItemID } ?? store.archivedItems.first { $0.id == state.selectedItemID })
                : nil)
    }

    /// The lens on screen. Teatro is never the saved lens: while a card is on stage the saved one waits for Esc (W16W).
    private var view: TickerHUDPresentation { controller.shownLens }
    /// The Teatro lens of the main window, while a card is on stage there.
    private var theater: TickerTheaterLensState? { floating ? nil : controller.theaterLens }
    // A preview does not open a conversation, freeze the inbox or send a read receipt.
    private var deck: Bool { view == .focus }
    private var isStage: Bool { view == .paths }
    private var collapsed: Bool { controller.layout.railCollapsed }
    private var motion: Animation { reduceMotion ? MiniBoxTheme.Motion.fade : MiniBoxTheme.Motion.settle }
    /// Changes when the stage needs a new decision to show.
    private var stageKey: [String] {
        isStage ? [view.rawValue, controller.visibleItems.first { reader.placement($0) == .needsYou }?.id.uuidString ?? ""] : []
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = floating && proxy.size.height <= TickerHUDPresentation.maxBarHeight
            // When the tools need a second column the rail grows to hold both (W16R).
            let railWidth = max(TickerRadarChrome.railWidth(metrics, floating: floating, collapsed: collapsed),
                                railColumnsWidth > 0 ? railColumnsWidth + railInsets.leading + 2 * railInsets.horizontal : 0)
            let width = proxy.size.width - railWidth
            let split = selected != nil && !isStage && !deck && width >= 770 * metrics.text
            VStack(spacing: 0) {
                if compact { bar } else {
                    if floating {
                        windowHeader(compact: proxy.size.width < 440 * metrics.text)
                        Rectangle().fill(palette.line).frame(height: TickerRadarChrome.hairline)
                    }
                    HStack(spacing: 0) {
                        rail.frame(width: railWidth)
                        VStack(spacing: 0) {
                            overdueBanner
                            // Foco sets its heading on this band itself, beside the lenses (W16S); Teatro closes its own
                            // top bar with the lenses (W16W).
                            if selected == nil && !deck && theater == nil { lensBand(EmptyView()) }
                            content(split: split, width: width).tickerRadarFrame("content")
                            // The stage has its own reply box: one field on screen.
                            if !deck && theater == nil && (selected == nil || controller.commandOpen) { commandBar(width: width) }
                        }
                    }
                    if deck && (selected == nil || controller.commandOpen) {
                        commandBar(width: proxy.size.width).padding(.horizontal, metrics.space(floating ? 4 : 24))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .center : .top)
            .background(MiniBoxGlassAwareFill(solid: palette.canvas))
            .clipShape(RoundedRectangle(cornerRadius: floating ? MiniBoxWindowLayout.cornerRadius : 0, style: .continuous))
            .overlay {
                // The window shell draws the rim of the floating Radar.
                if floating { handles(isBar: compact) }
            }
            .onChange(of: metrics, initial: true) { _, value in
                if floating { controller.updateMinimumSize(value) }
                if floating && compact { controller.fitBar(value) }
            }
        }
        .onChange(of: state.selectedItemID) { _, id in
            if id != nil, controller.commandOpen { controller.closeCommand() }
            // A card opened from elsewhere (the glass bar's notice) shows in the lens the Teatro came from.
            if id != nil, theater != nil { controller.leaveTheaterLens() }
        }
        .onChange(of: controller.visibleItems, initial: true) { _, items in
            Task { await controller.storyController.update(items) }
            controller.handsFree.reconcileFaixaSlots(items: items, reader: controller.reader)
        }
        .background(TickerHostWindowBinder(box: host))
        // ⌘⇧T opens Teatro from anywhere in this window; in the main window the glass bar shows the Teatro icon.
        .tickerTheaterShortcut(controller)
        // Esc: the large viewer first, then a choice in its undo window, then this window's own Esc.
        .tickerEscapeOrder(controller)
        .miniBoxPlaceTool(floating ? nil : controller.theaterPlaceTool)
        .background {
            // ⌘⇧A has one path per surface: the floating panel's performKeyEquivalent, Modo Livre's
            // reading handler, and the visible whisper button of the main window.
            if floating {
                Button("", action: controller.toggleMaximize).keyboardShortcut("f", modifiers: [.command, .shift])
                    .opacity(0).accessibilityHidden(true)
            }
        }
        .onAppear {
            // The main window can stage a card in this Radar while it is on screen (W16W).
            if !floating { controller.surfaceHost = host }
            // The main Radar survives a trip to another page. Resume the preview unless a draft needs the reading.
            if !floating, deck, state.selectedItemID != nil, !controller.hasUnsavedUserDraft { controller.closeDetail() }
            if controller.focusedDecision != nil { state.isUserEditing = true }
        }
        .task(id: stageKey) { if isStage, selected == nil { controller.openNextDecision() } }
        .onReceive(NotificationCenter.default.publisher(for: MiniBoxUnifiedSurfaceBus.stopObserverVoiceNotification)) { note in
            guard note.object == nil || (note.object as? NSWindow) === host.window else { return }
            controller.voice.stopListening(commitFinal: false)
            controller.decisionVoice.stopListening(commitFinal: false)
            controller.handsFree.cancelWhisper()
        }
        .onDisappear {
            if !floating {
                controller.endEditing()
                if controller.surfaceHost === host { controller.surfaceHost = nil }
            }
        }
        .environment(\.colorScheme, .dark)
        .buttonStyle(.plain)
        .font(metrics.font(12, weight: .medium))
    }

    /// The corners are large, because the round shape cuts away the pixels next to the real corner.
    @ViewBuilder private func handles(isBar: Bool) -> some View {
        if !isBar {
            Path { path in
                for step in [CGFloat(5), 10] {
                    path.move(to: CGPoint(x: 12 - step, y: 12))
                    path.addLine(to: CGPoint(x: 12, y: 12 - step))
                }
            }
            .stroke(palette.tertiaryText.opacity(0.8), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            .frame(width: 12, height: 12).padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        let kinds: [TickerResizeHandleKind] = isBar ? [.leading, .trailing] : [.leading, .trailing, .top, .bottom, .bottomLeading, .bottomTrailing]
        ForEach(kinds, id: \.self) { edge in
            let side = edge == .leading || edge == .trailing
            let horizontal = edge == .bottom || edge == .top
            TickerSurfaceResizeHandle(handle: edge, onBegin: controller.beginGesture, onEnd: controller.finishGesture)
                .frame(width: horizontal ? nil : (side ? 7 : 24), height: side ? nil : (horizontal ? 7 : 24))
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: horizontal ? (edge == .top ? .top : .bottom) : (edge == .leading || edge == .bottomLeading ? .bottomLeading : .bottomTrailing))
        }
    }

    // MARK: - Bar

    @ViewBuilder
    private var bar: some View {
        if controller.hasPendingDeliveryTicks {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                barContent(now: context.date)
            }
        } else {
            barContent(now: Date())
        }
    }

    private func barContent(now: Date) -> some View {
        let waiting = items.filter { reader.placement($0) == .needsYou }
        let incoming = controller.incomingDecision
        // A question that blocks an agent comes first, then known needs, then a message nobody has read yet.
        let lead = incoming.flatMap { $0.hasPendingInteraction ? $0 : nil } ?? waiting.first ?? incoming
        let overdue = controller.overdueAnsweredItems(now: now)
        let firstOverdue = overdue.first
        let answered = (lead == nil && firstOverdue == nil) ? store.items.first { $0.id == controller.answeredID } : nil
        let answeredEvaluation = answered.flatMap { controller.barDeliveryEvaluation(for: $0, now: now) }
        let unread = items.filter { !$0.isRead && reader.placement($0) == .goodToKnow }.count
        return HStack(spacing: metrics.space(9)) {
            if controller.archiveNoticeCount > 0 {
                undoPill
            } else if lead == nil, let overdueItem = firstOverdue,
                      let eval = controller.barDeliveryEvaluation(for: overdueItem, now: now) {
                TickerOverdueAttentionRow(
                    source: overdueItem.source,
                    evaluation: eval,
                    extraCount: overdue.count - 1,
                    compact: false,
                    onOpen: { controller.open(overdueItem) },
                    onDismiss: { controller.dismissOverdueAttention(for: overdueItem) }
                )
            } else {
                Button {
                    if let item = lead ?? answered { controller.open(item) } else { controller.present(view) }
                } label: {
                    HStack(spacing: metrics.space(9)) {
                        Circle()
                            .fill(barDotColor(lead: lead, answeredEvaluation: answeredEvaluation))
                            .frame(width: metrics.icon(8), height: metrics.icon(8))
                        if let item = lead ?? answered {
                            Text(item.source).foregroundStyle(palette.secondaryText).lineLimit(1).fixedSize()
                            Text(answeredEvaluation?.shortLabel ?? controller.news(item) ?? controller.line(item))
                                .foregroundStyle(barTextColor(answeredEvaluation: answeredEvaluation))
                                .lineLimit(1)
                        } else {
                            Text(unread == 0 ? "Tudo em dia" : "Tudo em dia · \(unread) para saber")
                                .foregroundStyle(palette.secondaryText).lineLimit(1)
                        }
                    }.contentShape(Rectangle())
                }
                .font(metrics.font(14, weight: .semibold)).help(lead?.text ?? answered?.text ?? "Abrir o Radar")
                .accessibilityLabel(lead?.text ?? answered?.text ?? "Abrir o Radar")
            }
            Spacer(minLength: 0)
            if lead != nil, controller.archiveNoticeCount == 0,
               let overdueItem = firstOverdue,
               let eval = controller.barDeliveryEvaluation(for: overdueItem, now: now) {
                TickerOverdueAttentionRow(
                    source: overdueItem.source,
                    evaluation: eval,
                    extraCount: overdue.count - 1,
                    compact: true,
                    onOpen: { controller.open(overdueItem) },
                    onDismiss: { controller.dismissOverdueAttention(for: overdueItem) }
                )
                .fixedSize()
            }
            if let lead, controller.archiveNoticeCount == 0 { TickerQuickAnswers(controller: controller, item: lead) }
            if waiting.count > 1 {
                Text("+\(waiting.count - 1)").monospacedDigit().foregroundStyle(palette.secondaryText).help("Outras esperando você")
            }
            if floating {
                MiniBoxBarButton(icon: controller.presentationMode.mode.symbolName, controller.presentationMode.mode.toggleLabel) {
                    controller.togglePresentationMode()
                }
            }
            TickerTheaterButton(controller: controller)
            MiniBoxBarButton(icon: "chevron.down", "Abrir o Radar") { controller.present(view) }
            if floating { MiniBoxBarButton(icon: "xmark", "Esconder o Radar") { controller.hideHUD() } }
        }
        .padding(.leading, metrics.space(16)).padding(.trailing, metrics.space(8))
        .frame(maxWidth: .infinity).frame(height: metrics.controlHeight(42))
        .foregroundStyle(palette.primaryText)
        .miniBoxWindowDragHandle()
    }

    @ViewBuilder
    private var overdueBanner: some View {
        if controller.hasPendingDeliveryTicks {
            TimelineView(.periodic(from: .now, by: 5)) { context in
                overdueBannerContent(now: context.date)
            }
        } else {
            overdueBannerContent(now: Date())
        }
    }

    @ViewBuilder
    private func overdueBannerContent(now: Date) -> some View {
        let overdue = controller.overdueAnsweredItems(now: now)
        if let first = overdue.first,
           let eval = controller.barDeliveryEvaluation(for: first, now: now) {
            let style = MiniBoxTheme.VetoGlass.deliveryToneStyle(for: .attention)
            VStack(spacing: 0) {
                TickerOverdueAttentionRow(
                    source: first.source,
                    evaluation: eval,
                    extraCount: overdue.count - 1,
                    compact: false,
                    onOpen: { controller.open(first) },
                    onDismiss: { controller.dismissOverdueAttention(for: first) }
                )
                .padding(.horizontal, metrics.space(14))
                .padding(.vertical, metrics.space(8))
                .background(MiniBoxTheme.VetoGlass.row)
                Rectangle().fill(style.borderColor).frame(height: 1)
            }
        }
    }

    private func barDotColor(lead: TickerItem?, answeredEvaluation: TickerDeliveryPhase.Evaluation?) -> Color {
        if let lead {
            return (reader.placement(lead) == .needsYou || reader.reading(for: lead) == nil)
                ? RadarGlass.amber
                : RadarGlass.metric
        }
        if let answeredEvaluation {
            return MiniBoxTheme.VetoGlass.deliveryToneStyle(for: answeredEvaluation.tone).dotColor
        }
        return RadarGlass.metric
    }

    private func barTextColor(answeredEvaluation: TickerDeliveryPhase.Evaluation?) -> Color {
        guard let answeredEvaluation else { return palette.primaryText }
        switch answeredEvaluation.tone {
        case .attention, .failed:
            return MiniBoxTheme.VetoGlass.deliveryToneStyle(for: answeredEvaluation.tone).inkColor
        default:
            return palette.primaryText
        }
    }

    // MARK: - Header

    /// The detached window's only row above the content: where you are and the window controls.
    /// The tools and the modes live in the rail, as in the main window.
    private func windowHeader(compact: Bool) -> some View {
        let count = items.filter { reader.placement($0) == .needsYou }.count
        let status = count == 0 ? "Tudo em dia" : TickerPlacement.needsYou.label(count)
        return HStack(spacing: compact ? 2 : metrics.space(4)) {
            Image(systemName: "dot.radiowaves.left.and.right").font(metrics.iconFont(16, weight: .semibold))
                .foregroundStyle(RadarGlass.amber)
                .symbolEffect(.bounce, value: reduceMotion ? 0 : count).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                if !compact { Text(status).fixedSize() }
                Text(TickerRadarChrome.compactStatus(count)).lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
            }
            .font(metrics.font(14, weight: .semibold)).foregroundStyle(palette.primaryText)
            .accessibilityLabel(status)
            Spacer(minLength: 0)
            TickerTheaterButton(controller: controller)
            MiniBoxBarButton(icon: controller.isMaximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                             controller.isMaximized ? "Restaurar tamanho" : "Maximizar janela", keycap: "⌘⇧F", action: controller.toggleMaximize)
            MiniBoxBarButton(icon: controller.presentationMode.mode.symbolName, controller.presentationMode.mode.toggleLabel) {
                controller.togglePresentationMode()
            }
            MiniBoxBarButton(icon: "chevron.up", "Recolher para a barra", action: controller.collapse)
            MiniBoxBarButton(icon: "xmark", "Esconder o Radar") { controller.hideHUD() }
        }
        .padding(.leading, compact ? 10 : metrics.space(16)).padding(.trailing, compact ? 8 : metrics.space(8))
        .frame(maxWidth: .infinity).frame(height: metrics.controlHeight(TickerRadarChrome.floatingHeaderHeight))
        .miniBoxWindowDragHandle()
    }

    @ViewBuilder private var cardTools: some View {
        if let selected {
            if !floating {
                MiniBoxBarButton(icon: "rectangle.portrait.and.arrow.right", "Destacar na mesa") {
                    TickerDesktopReading.show(item: selected, controller: controller, palette: palette, scale: metrics)
                }
            }
            MiniBoxBarButton(icon: "archivebox", "Arquivar", keycap: "E") {
                controller.archiveItem(selected)
            }
            MiniBoxBarButton(icon: "sparkles", "Perguntar ao Chat", color: RadarGlass.amber) {
                openTickerItemInPiQuickChat(selected)
            }
            whisperButton(for: selected)
            // Teatro lives in the top bar (the window header, or the main window's glass bar) and opens this card.
        }
    }

    /// The visible `⌘⇧A` AudioBrief Whisper button. With no card open it reads the lead waiting message.
    @ViewBuilder private func whisperButton(for item: TickerItem?) -> some View {
        let isOn = controller.handsFree.whisperPlayer.isActive
        let button = MiniBoxBarButton(icon: TickerWhisperChrome.symbol(isActive: isOn), TickerWhisperChrome.title(isActive: isOn),
                                      keycap: TickerWhisperChrome.keycap, color: RadarGlass.amber, isOn: isOn) {
            controller.toggleAudioWhisper(for: item)
        }
        if floating {
            button
        } else {
            button.keyboardShortcut("a", modifiers: [.command, .shift])
        }
    }

    @ViewBuilder private var floatButton: some View {
        if let floatingRadar {
            let isOut = controller.config.isHUDVisible
            let help = isOut ? "Esconder a janela flutuante" : "Flutuar o Radar sobre os outros apps"
            MiniBoxBarButton(icon: isOut ? "pip.fill" : "pip", help, color: RadarGlass.amber, isOn: isOut) {
                floatingRadar.toggleHUD()
            }
        }
    }

    @ViewBuilder private var notices: some View {
        let outside = controller.outside.count
        let fresh = controller.frozenItems.map { frozen in
            let known = Set(frozen.map(\.id))
            return controller.visibleItems.filter { !known.contains($0.id) && !$0.isRead && reader.placement($0) != .filtered }.count
        } ?? 0
        ForEach(state.pinnedFilters, id: \.self) { filter in
            notice("line.3.horizontal.decrease.circle.fill", "Tirar o filtro " + filter.label) {
                controller.changeFilters(state.pinnedFilters.filter { $0 != filter })
            }
        }
        if outside > 0 { notice("line.3.horizontal.decrease.circle", "Ver decisões fora do filtro (\(outside))", action: controller.revealOutside) }
        if let item = controller.incomingDecision, selected != nil, !isStage {
            notice("bell.badge", "Abrir nova decisão de \(item.source)") { controller.open(item) }
        } else if fresh > 0, !isStage {
            notice("arrow.clockwise", "Atualizar a lista de mensagens (\(fresh))", action: controller.closeDetail)
        }
    }

    private var pendingButton: some View {
        let onlyPending = state.pinnedFilters == [.pending]
        return MiniBoxBarButton(icon: "hand.raised", onlyPending ? "Mostrar todas as mensagens" : "Mostrar só decisões",
                                color: RadarGlass.amber, isOn: onlyPending) {
            controller.changeFilters(onlyPending ? [] : [.pending])
        }
    }

    private var dictateButton: some View {
        let listening = controller.voice.state.isListening
        return MiniBoxBarButton(icon: "mic", listening ? "Parar de ditar" : "Ditar", color: RadarGlass.metric,
                                isOn: listening, action: controller.toggleVoice)
    }

    @ViewBuilder private var archiveAllButton: some View {
        let done = store.activeItems.filter(TickerStore.isBatchArchivable).count
        MiniBoxBarButton(icon: "archivebox.circle", "Arquivar tudo que não espera resposta (\(done))") {
            controller.archiveCompleted()
        }
        .disabled(done == 0).opacity(done == 0 ? 0.45 : 1)
    }

    private var archivedButton: some View {
        MiniBoxBarButton(icon: "tray.full", "Ver arquivadas (\(store.archivedItems.count))", isOn: showArchive) {
            restoreFailed = false
            showArchive = true
        }
        .popover(isPresented: $showArchive) { archiveDrawer }
    }

    /// Silence is turned on in Ajustes. While it is on, the rail says so and turns it off in one click.
    @ViewBuilder private var silenceNotice: some View {
        if controller.urgency.dndEnabled {
            notice("bell.slash.fill", "Avisos em silêncio · Reativar") { controller.urgency.dndEnabled = false }
        }
    }

    private var railDivider: some View {
        Rectangle().fill(RadarGlass.hairline).frame(height: 0.5).padding(.horizontal, 4)
    }

    /// The rail holds the tools; the lenses are the segment over the content (rail option B, 2026-12-15).
    private var rail: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(floating ? 16 : 20), style: .continuous)
        return VStack(spacing: metrics.space(floating ? 6 : 8)) {
            MiniBoxBarButton(icon: "sidebar.left", collapsed ? "Mostrar ferramentas" : "Recolher ferramentas") {
                withAnimation(motion) { controller.layout.railCollapsed.toggle() }
            }
            .tickerRadarFrame("rail.toggle")
            if !collapsed { fittedRailTools }
        }
        .environment(\.miniBoxBarTooltipSide, .trailing)
        .brightness(0.16)
        .padding(.vertical, metrics.space(collapsed ? 3 : floating ? 6 : 10))
        .padding(.horizontal, railInsets.horizontal)
        .background(RadarGlass.surface, in: shape)
        .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.5))
        .tickerRadarFrame("rail")
        .padding(.leading, railInsets.leading)
        .padding(.vertical, metrics.space(floating ? 8 : 14))
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// The rail's inner side padding and its gap to the window's leading edge.
    private var railInsets: (horizontal: CGFloat, leading: CGFloat) {
        (metrics.space(collapsed || floating ? 0 : 6), metrics.space(collapsed ? (floating ? 3 : 5) : (floating ? 6 : 12)))
    }

    /// The rail is only as tall as its tools (W16R). A shorter window first closes the gaps between the icons, step by
    /// step; then the actions move into a second visible column beside the finding tools and the rail grows wider.
    /// Every tool stays a visible icon with its name on hover. Only when even two columns do not fit does the rail
    /// scroll, with a fade at the edge that tells more icons wait there. Never a `…` menu.
    @ViewBuilder private var fittedRailTools: some View {
        let gaps = TickerRadarChrome.railGaps(metrics, floating: floating)
        ViewThatFits(in: .vertical) {
            railTools(gap: gaps.regular)
            railTools(gap: gaps.closer)
            railTools(gap: gaps.tightest)
            railColumns(gap: gaps.closer)
            ScrollView { railTools(gap: gaps.tightest) }.scrollIndicators(.hidden).tickerRadarEdgeFade()
        }
    }

    private func railTools(gap: CGFloat) -> some View {
        VStack(spacing: gap) {
            railFinding
            railDivider
            railActions
            railDivider
            optionsButton
        }
        .fixedSize(horizontal: false, vertical: true)
        .tickerRadarFrame("rail.tools")
        .onAppear { railColumnsWidth = 0 }
    }

    /// The same tools in two columns: finding on the left, acting on the right, each column in its usual order.
    private func railColumns(gap: CGFloat) -> some View {
        HStack(alignment: .top, spacing: gap) {
            VStack(spacing: gap) { railFinding }
            Rectangle().fill(RadarGlass.hairline).frame(width: 0.5).padding(.vertical, 4)
            VStack(spacing: gap) {
                railActions
                railDivider
                optionsButton
            }
        }
        .fixedSize()
        .tickerRadarFrame("rail.tools")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { railColumnsWidth = $0 }
        .onDisappear { railColumnsWidth = 0 }
    }

    /// The tools that choose what the list shows: sources, decisions only, history, story, the notices.
    @ViewBuilder private var railFinding: some View {
        MiniBoxBarButton(icon: "person.2", "Ver fontes e filtros", color: RadarGlass.orange,
                         isOn: showSources || controller.browsing) { showSources.toggle() }
            .popover(isPresented: $showSources, arrowEdge: .trailing) { sources.environment(\.miniBoxBarTooltipSide, .bottom) }
        pendingButton
        if selected == nil { TickerHistoryButton(controller: controller) }
        storyButton
        notices
    }

    /// The tools that act on the messages: read aloud, archive, the archive, silence, the floating window.
    @ViewBuilder private var railActions: some View {
        if selected == nil, !items.isEmpty { whisperButton(for: nil) }
        archiveAllButton
        archivedButton
        silenceNotice
        floatButton
    }

    /// Where the segment sits in its band: from the top and from the trailing edge of the content.
    private var lensInset: (top: CGFloat, trailing: CGFloat) {
        (metrics.space(floating ? 8 : 12), metrics.space(floating ? 12 : 28))
    }

    /// The lenses in their own band above the content (W16R). The list and the Foco deck scroll below the band, so no
    /// card ever passes under the segment; the scroll's top fade starts at the band's lower edge. `leading` shares the
    /// band's line: Foco's heading, the section name and the pager (W16S); it takes the room the lenses leave.
    private func lensBand(_ leading: some View) -> some View {
        HStack(spacing: metrics.space(12)) {
            leading.frame(maxWidth: .infinity, alignment: .leading)
            lensSegment(wide: !floating).tickerRadarFrame("lens")
        }
        .padding(.top, lensInset.top).padding(.bottom, metrics.space(floating ? 4 : 6)).padding(.trailing, lensInset.trailing)
    }

    /// The lenses as one segmented capsule at the top right of the content. In the main window the chosen lens shows
    /// its name; the detached window shows icons only. Each lens has its name and number key on hover; 1 to 6 choose.
    /// Teatro, the last, stages a card in the main window and opens the Teatro window from the detached one (W16W).
    private func lensSegment(wide: Bool) -> some View {
        let side = metrics.controlHeight(30)
        return HStack(spacing: metrics.space(2)) {
            ForEach(TickerRadarChrome.lenses, id: \.mode) { mode, name, shortcut in
                let on = mode == view
                let empty = mode == .theater && !on && controller.theaterTarget == nil
                Button { controller.present(mode) } label: {
                    HStack(spacing: metrics.space(6)) {
                        Image(systemName: mode.symbolName).font(metrics.font(14, weight: .semibold))
                        if on && wide { Text(mode.title).font(metrics.font(13, weight: .semibold)).fixedSize() }
                    }
                    .foregroundStyle(on ? RadarGlass.orange : RadarGlass.primary)
                    .padding(.horizontal, metrics.space(on && wide ? 12 : 7))
                    .frame(minWidth: side, minHeight: side)
                    .background {
                        if on {
                            Capsule().fill(RadarGlass.orange.opacity(0.17)).matchedGeometryEffect(id: "lens", in: lensSpace)
                        }
                    }
                    .miniBoxFocusRing(cornerRadius: side / 2, outset: 0)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .miniBoxIconLabel(name: name, shortcut: shortcut, side: .bottom)
                .disabled(empty).opacity(empty ? 0.45 : 1)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: view)
        .padding(metrics.space(3))
        .background(RadarGlass.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.5))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Modos do Radar")
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            HStack {
                Text("Fontes e filtros").font(metrics.font(17, weight: .semibold))
                Spacer()
                TickerAIChannelFilterButton(filter: $controller.channelFilter, palette: palette)
            }
            ScrollView {
                TickerAIChannelTabs(controller: controller, channels: controller.channelSummaries, palette: palette, vertical: true)
            }.frame(maxHeight: 360).fixedSize(horizontal: false, vertical: true)
            if let hint = controller.hint, selected == nil { hintLine(hint, vertical: true) }
        }
        .padding(metrics.space(16)).frame(width: 260 * metrics.text)
        .foregroundStyle(palette.primaryText)
        .miniBoxPopoverGlass()
    }

    private var optionsButton: some View {
        MiniBoxBarButton(icon: "slider.horizontal.3", "Personalizar") { showOptions = true }
            .popover(isPresented: $showOptions) { TickerRadarOptions(controller: controller) }
    }

    @ViewBuilder private var storyButton: some View {
        if view == .list, !controller.browsing, controller.storyController.stories.contains(where: { $0.events.count > 1 }) {
            TickerStoryToggle(stories: controller.storyController)
        }
    }

    private func hintLine(_ hint: TickerRadarHint, vertical: Bool = false) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: metrics.space(10)))
        return layout {
            HStack {
                Image(systemName: hint.view.symbolName).foregroundStyle(RadarGlass.amber)
                Text(hint.text).lineLimit(vertical ? nil : 2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                TickerPill(title: "Ver") {
                    controller.layout.closedHints.insert(hint.id)
                    controller.present(hint.view)
                    if hint.id == TickerRadarHint.filteredID { controller.showFiltered = true }
                }
                MiniBoxBarButton(icon: "xmark", "Não sugerir mais") { controller.layout.closedHints.insert(hint.id) }
            }
        }
        .font(metrics.font(.callout)).foregroundStyle(palette.primaryText)
        .padding(.leading, metrics.space(16)).padding(.trailing, metrics.space(8)).padding(.vertical, metrics.space(6))
        .background(MiniBoxGlassAwareFill(solid: palette.elevated, glass: RadarGlass.row),
                    in: RoundedRectangle(cornerRadius: vertical ? 14 : 0))
    }

    private func notice(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        MiniBoxBarButton(icon: symbol, label, color: RadarGlass.amber, isOn: true, action: action)
    }

    private var archiveDrawer: some View {
        MiniBoxPopoverShell(size: .compact) {
            MiniBoxPopoverHeader(icon: "archivebox", accent: RadarGlass.metric, title: "Arquivadas",
                                 subtitle: "Mais recentes primeiro", badge: "\(store.archivedItems.count)")
            if store.archivedItems.isEmpty { Text("Nenhuma mensagem arquivada.").foregroundStyle(RadarGlass.tertiary) }
            if restoreFailed {
                Text(store.lastPersistenceError ?? "Fila cheia. Arquive uma mensagem antes de restaurar.").foregroundStyle(RadarGlass.amber)
            }
            ForEach(store.archivedItems) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.source).font(metrics.font(.caption)).foregroundStyle(RadarGlass.tertiary)
                        Text(item.text).lineLimit(2).help(item.text)
                    }
                    Spacer()
                    TickerPill(title: "Restaurar") {
                        restoreFailed = !controller.restoreArchive([item.id])
                        if store.archivedItems.isEmpty { showArchive = false }
                    }
                }
                Rectangle().fill(palette.divider).frame(height: 0.5)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var undoPill: some View {
        let count = controller.archiveNoticeCount
        if count > 0 {
            Button {
                if !controller.undoArchive() { restoreFailed = true; showArchive = true }
            } label: {
                HStack(spacing: metrics.space(6)) {
                    Text(count == 1 ? "Arquivada" : "\(count) arquivadas")
                    Text("Desfazer").bold().foregroundStyle(RadarGlass.metric)
                }
                .font(metrics.font(.callout)).lineLimit(1)
                .padding(.horizontal, metrics.space(12)).frame(minHeight: metrics.controlHeight(28))
                .background(palette.card, in: Capsule()).overlay(Capsule().strokeBorder(palette.divider))
            }.help("Desfazer (⌘Z)").padding(.vertical, metrics.space(4))
        }
    }

    /// The one composer: a glass capsule under the content, in both hosts.
    private func commandBar(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let message = controller.voice.state.errorMessage {
                Text(message).foregroundStyle(RadarGlass.amber).padding(6).background(RadarGlass.row, in: Capsule())
            }
            HStack(spacing: metrics.space(8)) {
                // In a narrow window the field itself opens the command; the icon would squeeze the placeholder.
                if width >= 420 * metrics.text {
                    MiniBoxBarButton(icon: "terminal", "Comando ou pergunta ao Chat") {
                        controller.openCommand()
                        commandFocused = true
                    }
                }
                TextField("Pergunta ou comando…", text: $controller.command,
                          prompt: Text("Pergunta ou comando…").foregroundColor(RadarGlass.secondary))
                    .textFieldStyle(.plain).font(metrics.font(16)).focused($commandFocused)
                    .onSubmit(controller.sendCommand)
                    .onChange(of: commandFocused) { _, active in
                        if active, !controller.commandOpen { controller.openCommand() }
                        if !active, controller.commandOpen, controller.command.isEmpty { controller.closeCommand() }
                    }
                    .onChange(of: controller.commandOpen, initial: true) { _, open in commandFocused = open }
                if controller.commandUndo != nil {
                    MiniBoxBarButton(icon: "arrow.uturn.backward", "Desfazer comando", action: controller.undoCommand)
                }
                if controller.commandOpen {
                    MiniBoxBarButton(icon: "xmark", "Fechar comando", action: controller.closeCommand)
                }
                dictateButton
                if width >= 520 * metrics.text {
                    Text("Chat · Auto").font(metrics.font(.callout)).foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 12).frame(minHeight: 30).background(palette.line, in: Capsule()).fixedSize()
                }
                Button(action: controller.sendCommand) {
                    Image(systemName: "arrow.up").font(metrics.font(16, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.Obsidian.darkInk)
                        .frame(width: metrics.controlHeight(34), height: metrics.controlHeight(34))
                        .background(MiniBoxTheme.GlassShell.send, in: Circle())
                }.miniBoxIconLabel(name: "Enviar", shortcut: "Enter")
            }
            .environment(\.miniBoxBarTooltipSide, .top)
            .foregroundStyle(palette.primaryText)
            .padding(floating ? 8 : 13).padding(.leading, floating ? 6 : 10)
            .background(RadarGlass.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(MiniBoxTheme.GlassShell.composerRim))
            .shadow(color: .black.opacity(0.28), radius: 12, y: 6)
        }.padding(metrics.space(floating ? 8 : 16))
            .padding(.bottom, floating ? 0 : deck ? 8 : 24)
    }

    // MARK: - List and detail

    @ViewBuilder private func content(split: Bool, width: CGFloat) -> some View {
        let available = max(0, width - 10)
        // Leave two readable lines for a long title even with a legacy 24% split.
        let listMinimum = view == .list ? 266 * metrics.text : 180 * metrics.text
        let queueMin = min(available * 0.34, max(metrics.space(196), listMinimum))
        let detailMin = min(available * 0.65, max(metrics.space(344), 340 * metrics.text))
        let queueWidth = state.listWidth(available: available, minimum: queueMin, otherMinimum: detailMin)
        Group {
            if split, let item = selected {
                HStack(spacing: 0) {
                    overview(width: queueWidth, beside: true).safeAreaInset(edge: .bottom, spacing: 0) { undoPill }.frame(width: queueWidth)
                    MiniBoxSplitDivider(state: state, available: available, minimum: queueMin, otherMinimum: detailMin)
                    opened(item)
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 22)))
            } else {
                // The card rises over the list, and goes back up to where its answer stays.
                ZStack {
                    if isStage || selected == nil {
                        overview(width: width).safeAreaInset(edge: .bottom, spacing: 0) { undoPill }.transition(.opacity)
                    }
                    if let item = selected, !isStage {
                        opened(item).safeAreaInset(edge: .bottom, spacing: 0) { undoPill }
                            .background(MiniBoxGlassAwareFill(solid: palette.canvas))
                            .transition(reduceMotion ? .opacity : .asymmetric(
                                insertion: .offset(y: 26).combined(with: .opacity),
                                removal: .scale(scale: 0.86, anchor: .top).combined(with: .offset(y: -34)).combined(with: .opacity)))
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(motion, value: state.selectedItemID)
        // Reduce Motion: the Teatro lens comes and goes at once.
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: theater == nil)
        .clipped()
    }

    /// `beside` is true when the list shares the window with an open card: only then does it fold into a narrow column.
    @ViewBuilder private func overview(width: CGFloat, beside: Bool = false) -> some View {
        if let theater {
            TickerTheaterLensView(controller: controller, lens: theater, lenses: AnyView(lensSegment(wide: true)))
                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.985)))
        }
        else if deck { TickerFocusDeck(controller: controller, palette: palette) { AnyView(lensBand($0)) } }
        else if isStage { stage }
        else if items.isEmpty { empty }
        else {
            ScrollViewReader { proxy in
                switch view {
                case .columns: TickerColumnsView(controller: controller, palette: palette, items: items)
                case .recap: TickerRecapView(controller: controller, palette: palette)
                default: feed(width: width, beside: beside).onChange(of: state.selectedItemID) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
        }
    }

    private func feed(width: CGFloat, beside: Bool) -> some View {
        let rows = controller.feedRows(items)
        let cut = rows.cut
        let grouping = controller.layout.listGrouping
        // Alone in the window, a narrow list keeps the full rows (Mock A) and wraps the answers under the text.
        let compact = beside && TickerRadarLayout.compactList(width: width, text: metrics.text, wasCompact: compactList)
        let layout: TickerRadarRow.Layout = compact ? .compact : .list(wide: width >= 760 * metrics.text)
        let lines = lineRows(beside: beside)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows.groups) { group in
                    if compact, group.id != rows.groups.first?.id { sidebarLine }
                    TickerSectionHeader(title: group.title, closed: controller.layout.isCollapsed(group), compact: compact) {
                        controller.layout.toggle(group)
                    }
                    if !controller.layout.isCollapsed(group) {
                        ForEach(group.items) { item in
                            let hides = grouping == .agent && group.id != "requests"
                            if lines {
                                TickerRadarLineRow(controller: controller, palette: palette, item: item, hidesSource: hides).id(item.id)
                            } else {
                                TickerRadarRow(controller: controller, palette: palette, item: item, hidesSource: hides,
                                               layout: layout, readingSpace: reduceMotion || selected != nil ? nil : readingSpace)
                                    .id(item.id)
                            }
                        }
                    }
                }
                .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: controller.inlineSends)
                ForEach(rows.daily) { group in
                    DisclosureGroup {
                        ForEach(group.items) { item in
                            if lines { TickerRadarLineRow(controller: controller, palette: palette, item: item).id(item.id) } else { row(item) }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: metrics.space(4)) {
                            Text("Resumo diário · " + group.title + " · \(group.items.count)").font(metrics.font(13, weight: .semibold))
                            Text(group.items.prefix(3).map(controller.line).joined(separator: " · "))
                                .lineLimit(2).font(metrics.font(.caption)).foregroundStyle(palette.secondaryText)
                        }
                    }.padding(metrics.space(10))
                    .background(RadarGlass.row, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous))
                }
                if !cut.isEmpty {
                    if compact { sidebarLine }
                    TickerFilteredSection(controller: controller, palette: palette, items: cut, compact: compact, inSidebar: compact, lines: lines)
                }
            }
            .padding(.horizontal, metrics.space(compact ? 7 : lines ? 12 : 24))
            .padding(.vertical, metrics.space(lines ? 6 : 14))
        }
        .tickerRadarEdgeFade()
        .radarPane(compact)
        .padding(.leading, compact ? (floating ? 4 : 9) : 0)
        .padding(.trailing, compact && floating ? 6 : 0)
        .padding(.vertical, compact ? (floating ? 8 : 12) : 0)
        .onChange(of: compact, initial: true) { _, value in compactList = value }
    }

    /// One-line rows: the detached Lista, alone in its window.
    private func lineRows(beside: Bool) -> Bool {
        TickerRadarLayout.usesLineRows(place: controller.place, view: view, beside: beside)
    }

    private var sidebarLine: some View {
        Rectangle().fill(RadarGlass.hairline).frame(height: 0.5)
            .padding(.horizontal, 9).padding(.vertical, 10)
    }

    private func row(_ item: TickerItem, hidesSource: Bool = false) -> some View {
        TickerRadarRow(controller: controller, palette: palette, item: item, hidesSource: hidesSource).id(item.id)
    }

    private var empty: some View {
        TickerRadarEmpty(title: TickerRadarChrome.emptyTitle(filtered: !state.pinnedFilters.isEmpty || controller.browsing))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// One decision fills the window. Its answers stay at the bottom, always in the same place.
    @ViewBuilder private var stage: some View {
        if let item = selected {
            VStack(spacing: 0) {
                TickerDecisionBar(controller: controller, palette: palette, item: item)
                opened(item)
            }
        } else {
            TickerRadarEmpty(title: TickerRadarChrome.emptyTitle(filtered: false))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func opened(_ item: TickerItem) -> some View {
        let draft = store.decisions.draft(for: item)
        let stale = draft.isSuperseded && item.hasPendingInteraction
        return VStack(spacing: 0) {
            if stale {
                TickerPill(title: "A pergunta mudou · Recarregar", isPrimary: true) { controller.reload(item) }.padding(metrics.space(10))
            }
            detail(item, draft: draft).disabled(stale)
        }.id(item.id)
    }

    @ViewBuilder private func message(_ item: TickerItem, proxy: ScrollViewProxy) -> some View {
        if view == .paths, item.hasPendingInteraction { TickerPathsView(controller: controller, palette: palette, item: item) }
        else {
            TickerReadingView(item: item, controller: controller, palette: palette, scrollProxy: proxy,
                              readingSpace: view == .list && !reduceMotion ? readingSpace : nil)
        }
    }

    private static let talkEnd = "talk"

    private func detail(_ item: TickerItem, draft: TickerDecisionSession.Draft) -> some View {
        let inset = metrics.space(isGlass ? MiniBoxTheme.GlassShell.margin : 18)
        return VStack(spacing: 0) {
            HStack(spacing: metrics.space(4)) {
                // Esc goes back from Foco and from a one-line row of the detached Lista, unless a draft would be lost.
                TickerRadarChrome.backButton(controller)
                    .keyboardShortcut((deck || lineRows(beside: false)) && !controller.hasUnsavedUserDraft ? .cancelAction : nil)
                Spacer()
                HStack(spacing: 5) { cardTools }
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(RadarGlass.smoke, in: Capsule())
                    .overlay(Capsule().strokeBorder(RadarGlass.hairline, lineWidth: 0.5))
            }
            .padding(.horizontal, inset).padding(.top, metrics.space(floating ? 6 : 10))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: metrics.space(8)) {
                        message(item, proxy: proxy)
                        TickerConversationView(controller: controller, palette: palette, item: item)
                            .padding(.bottom, metrics.space(4)).id(Self.talkEnd)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, inset).padding(.vertical, metrics.space(4)).frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                // Opening an existing thread starts at the brief. Only new turns scroll to the reply.
                .onChange(of: controller.talkSize(item)) { previous, current in
                    guard current > previous else { return }
                    proxy.scrollTo(Self.talkEnd, anchor: .bottom)
                }
            }
            // Alone the dock is an elevated band with a lit top edge. On the glass shell it floats on the page,
            // with no band and no divider: the field itself is the glass capsule (Mock A).
            if !controller.commandOpen {
                TickerDock(controller: controller, palette: palette, item: item, draft: draft)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, inset).padding(.vertical, metrics.space(9))
                .frame(maxWidth: .infinity)
                .background(MiniBoxGlassAwareFill(solid: palette.elevated))
                .overlay(alignment: .top) { if !isGlass { Rectangle().fill(palette.specular).frame(height: 1) } }
                .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            }
        }
        .radarPane(view != .paths)
        .padding(.vertical, view != .paths ? (floating ? 8 : 12) : 0)
        .padding(.trailing, view != .paths ? (floating ? 6 : 14) : 0)
        .padding(.leading, view != .paths ? (floating ? 4 : 5) : 0)
    }
}
