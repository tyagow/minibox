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

/// Heights of the Radar chrome above the first card: one header, then one lens row, each with a 1 pt hairline.
enum TickerRadarChrome {
    static let lensRowHeight: CGFloat = 40
    static let floatingHeaderHeight: CGFloat = 44
    static let hairline: CGFloat = 1

    @MainActor static func backButton(_ controller: TickerHUDController) -> MiniBoxBarButton {
        let deck = controller.layout.view == .focus
        return MiniBoxBarButton(icon: "chevron.backward", deck ? "Voltar ao Foco" : "Voltar à lista", tooltipAlignment: .bottomLeading) {
            if controller.layout.view == .paths { controller.present(.list) }
            else { controller.closeDetail() }
        }
    }

    static func compactStatus(_ count: Int) -> String {
        count == 0 ? "✓" : count == 1 ? "1 precisa" : "\(count) precisam"
    }

    static func chromeAboveFirstCard(_ metrics: MiniBoxScaleMetrics, floating: Bool, glass: Bool = false) -> CGFloat {
        if glass && !floating { return 0 }
        let header = floating ? metrics.controlHeight(floatingHeaderHeight) + hairline : metrics.controlHeight(MiniBoxPlaceBar<EmptyView>.height)
        return header + metrics.controlHeight(lensRowHeight) + hairline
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
    @State private var copiedInstruction = false
    @State private var host = TickerHostWindowBox()
    @Namespace private var glide
    @Namespace private var readingSpace
    @State private var compactList = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.miniboxIsGlassShell) private var isGlass
    @FocusState private var commandFocused: Bool
    private let engine = TickerAILayerEngine.shared

    private var palette: TickerHUDPalette { .init(accent: controller.config.accentSwatch.color) }
    private var floating: Bool { controller.place == .floating }
    private var inShell: Bool { isGlass && !floating }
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

    private var view: TickerHUDPresentation { controller.layout.view }
    // A preview does not open a conversation, freeze the inbox or send a read receipt.
    private var deck: Bool { view == .focus }
    private var isStage: Bool { view == .paths }
    private var collapsed: Bool { controller.layout.railCollapsed }
    private var motion: Animation { reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.34, dampingFraction: 0.86) }
    /// Changes when the stage needs a new decision to show.
    private var stageKey: [String] {
        isStage ? [view.rawValue, controller.visibleItems.first { reader.placement($0) == .needsYou }?.id.uuidString ?? ""] : []
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = floating && proxy.size.height <= TickerHUDPresentation.maxBarHeight
            let railWidth = metrics.space(collapsed ? 38 : 64)
            let width = proxy.size.width - (inShell ? railWidth : 0)
            let split = selected != nil && !isStage && !deck && width >= (inShell ? 770 * metrics.text : (view == .list ? 640 : 900))
            VStack(spacing: 0) {
                if compact { bar } else {
                    if inShell {
                        HStack(spacing: 0) {
                            rail.frame(width: railWidth)
                            VStack(spacing: 0) {
                                overdueBanner
                                content(split: split, width: width)
                                if !deck && (selected == nil || controller.commandOpen) { commandBar }
                            }
                        }
                        if deck && (selected == nil || controller.commandOpen) { commandBar.padding(.horizontal, metrics.space(24)) }
                    } else {
                        header(split: split, width: proxy.size.width)
                        if floating { Rectangle().fill(palette.line).frame(height: 1) }
                        if controller.commandOpen { commandBar }
                        overdueBanner
                        // One calm lens row replaces the old view strip and the AI channel strip (two bars → one).
                        if selected == nil || split || isStage {
                            lensRow(width: proxy.size.width, showsChannels: showsChannelTabs(split: split))
                        }
                        content(split: split, width: proxy.size.width)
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
            if inShell, id != nil, controller.commandOpen { controller.closeCommand() }
        }
        .onChange(of: controller.visibleItems, initial: true) { _, items in
            Task { await controller.storyController.update(items) }
            controller.handsFree.reconcileFaixaSlots(items: items, reader: controller.reader)
        }
        .background(TickerHostWindowBinder(box: host))
        .background {
            // ⌘⇧A has one path per surface: the floating panel's performKeyEquivalent, Modo Livre's
            // reading handler, and the visible whisper button of the main window.
            if floating {
                Button("", action: controller.toggleMaximize).keyboardShortcut("f", modifiers: [.command, .shift])
                    .opacity(0).accessibilityHidden(true)
            }
        }
        .onAppear {
            // The main Radar survives a trip to another page. Resume the preview unless a draft needs the reading.
            if inShell, deck, state.selectedItemID != nil, !controller.hasUnsavedUserDraft { controller.closeDetail() }
            if controller.focusedDecision != nil { state.isUserEditing = true }
        }
        .task(id: stageKey) { if isStage, selected == nil { controller.openNextDecision() } }
        .onReceive(NotificationCenter.default.publisher(for: MiniBoxUnifiedSurfaceBus.stopObserverVoiceNotification)) { note in
            guard note.object == nil || (note.object as? NSWindow) === host.window else { return }
            controller.voice.stopListening(commitFinal: false)
            controller.decisionVoice.stopListening(commitFinal: false)
            controller.handsFree.cancelWhisper()
        }
        .onDisappear { if !floating { controller.endEditing() } }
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

    @ViewBuilder private func header(split: Bool, width: CGFloat) -> some View {
        let isCard = selected != nil && !split && !isStage
        let count = items.filter { reader.placement($0) == .needsYou }.count
        Group {
            if floating {
                floatingHeader(isCard: isCard, count: count, compact: width < 440 * metrics.text)
            } else {
                placeBar(isCard: isCard, count: count)
            }
        }.zIndex(20)
    }

    private func floatingHeader(isCard: Bool, count: Int, compact: Bool) -> some View {
        HStack(spacing: compact ? 2 : metrics.space(4)) {
            if controller.showingOutside || isCard {
                TickerRadarChrome.backButton(controller)
                    .keyboardShortcut(deck && !controller.hasUnsavedUserDraft ? .cancelAction : nil)
            }
            if !isCard && !compact {
                Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: metrics.icon(16), weight: .semibold)).foregroundStyle(RadarGlass.amber)
                    .symbolEffect(.bounce, value: reduceMotion ? 0 : count).accessibilityHidden(true)
            }
            let status = count == 0 ? "Tudo em dia" : TickerPlacement.needsYou.label(count)
            ViewThatFits(in: .horizontal) {
                if !compact { Text(status).fixedSize() }
                Text(TickerRadarChrome.compactStatus(count)).lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
            }
            .font(metrics.font(14, weight: .semibold)).foregroundStyle(palette.primaryText)
            .accessibilityLabel(status)
            notices
            Spacer(minLength: 0)
            cardTools
            if selected != nil && !isCard { groupDivider }
            if !isCard { listTools }
            if !compact { groupDivider }
            MiniBoxBarButton(icon: controller.isMaximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                             controller.isMaximized ? "Restaurar tamanho" : "Maximizar janela", keycap: "⌘⇧F", action: controller.toggleMaximize)
            MiniBoxBarButton(icon: controller.presentationMode.mode.symbolName, controller.presentationMode.mode.toggleLabel) {
                controller.togglePresentationMode()
            }
            MiniBoxBarButton(icon: "chevron.up", "Recolher para a barra", action: controller.collapse)
            MiniBoxBarButton(icon: "xmark", "Esconder o Radar") { controller.hideHUD() }
        }
        .padding(.leading, compact ? 10 : metrics.space(16)).padding(.trailing, compact ? 8 : metrics.space(8))
        .environment(\.miniboxScale, compact ? MiniBoxScaleMetrics(text: metrics.text) : metrics)
        .frame(maxWidth: .infinity).frame(height: metrics.controlHeight(TickerRadarChrome.floatingHeaderHeight))
        .miniBoxWindowDragHandle()
    }

    /// In the main window this header is the bar of the window.
    private func placeBar(isCard: Bool, count: Int) -> some View {
        let phrase = count == 0 ? "as IAs chamam você" : TickerPlacement.needsYou.label(count)
        let back: (() -> Void)? = controller.showingOutside || isCard ? { controller.closeDetail() } : nil
        return MiniBoxPlaceBar(symbol: "dot.radiowaves.left.and.right", name: "Radar", phrase: phrase, color: RadarGlass.amber,
                               isCalling: count > 0, onBack: back) {
            HStack(spacing: metrics.space(6)) {
                notices
                cardTools
                if selected != nil && !isCard { groupDivider }
                if !isCard { listTools }
                if floatingRadar != nil {
                    groupDivider
                    floatButton
                }
            }
        }
    }

    @ViewBuilder private var cardTools: some View {
        if let selected {
            if inShell {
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
            MiniBoxBarButton(icon: "rectangle.expand.vertical", "Expandir no Teatro", keycap: "⌘⇧T") {
                TickerTheaterWindowController.shared.open(item: selected, controller: controller)
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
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

    @ViewBuilder private var groupDivider: some View {
        if !floating {
            Color.clear.frame(width: 12, height: 1)
        } else {
            Rectangle().fill(palette.line).frame(width: 1, height: metrics.space(16))
                .padding(.horizontal, metrics.space(4)).accessibilityHidden(true)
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

    @ViewBuilder private var listTools: some View {
        HStack(spacing: 2) {
            if selected == nil { TickerHistoryButton(controller: controller) }
            if selected == nil, !items.isEmpty { whisperButton(for: nil) }
            if !items.isEmpty || !state.pinnedFilters.isEmpty { connectButton }
            pendingButton
            dictateButton
            groupDivider
            archiveTools
        }
    }

    private var connectButton: some View {
        MiniBoxBarButton(icon: copiedInstruction ? "checkmark" : "person.wave.2",
                         copiedInstruction ? connectTitle : "Copiar instrução para conectar uma IA",
                         color: RadarGlass.metric, isOn: copiedInstruction, action: copyInstruction)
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

    @ViewBuilder private var archiveTools: some View {
        let archived = store.archivedItems.count
        let done = store.activeItems.filter { !$0.hasPendingInteraction }.count
        Group {
            MiniBoxBarButton(icon: "archivebox.circle", "Arquivar tudo que não espera resposta (\(done))") {
                controller.archiveCompleted()
            }
            .disabled(done == 0).opacity(done == 0 ? 0.45 : 1)
            MiniBoxBarButton(icon: "tray.full", "Ver arquivadas (\(archived))", isOn: showArchive) {
                restoreFailed = false
                showArchive = true
            }
            .popover(isPresented: $showArchive) { archiveDrawer }
            if floatingRadar != nil {
                let silent = controller.urgency.dndEnabled
                MiniBoxBarButton(icon: silent ? "bell.slash.fill" : "bell", silent ? "Reativar avisos" : "Silenciar avisos",
                                 color: RadarGlass.amber, isOn: silent) {
                    controller.urgency.dndEnabled.toggle()
                }
            }
        }
    }

    private var railDivider: some View {
        Rectangle().fill(RadarGlass.hairline).frame(height: 0.5).padding(.horizontal, 4)
    }

    private var rail: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(20), style: .continuous)
        return VStack(spacing: metrics.space(8)) {
            MiniBoxBarButton(icon: "sidebar.left", collapsed ? "Mostrar ferramentas" : "Recolher ferramentas") {
                withAnimation(motion) { controller.layout.railCollapsed.toggle() }
            }
            if !collapsed {
                ScrollView {
                    VStack(spacing: metrics.space(9)) {
                        ForEach(Array(TickerHUDPresentation.allCases.filter { $0 != .bar }.enumerated()), id: \.element) { index, mode in
                            MiniBoxBarButton(icon: mode.symbolName, mode.title + " · " + mode.question, keycap: String(index + 1),
                                             color: RadarGlass.orange, isOn: mode == view && (!deck || selected == nil)) {
                                controller.present(mode)
                            }
                        }
                        railDivider
                        MiniBoxBarButton(icon: "person.2", "Ver fontes e filtros", color: RadarGlass.orange,
                                         isOn: showSources || controller.browsing) { showSources.toggle() }
                            .popover(isPresented: $showSources, arrowEdge: .trailing) { sources.environment(\.miniBoxBarTooltipSide, .bottom) }
                        connectButton
                        pendingButton
                        storyButton
                        if selected == nil { TickerHistoryButton(controller: controller) }
                        if selected == nil, !items.isEmpty { whisperButton(for: nil) }
                        notices
                        railDivider
                        floatButton
                        optionsButton
                        archiveTools
                    }
                }.scrollIndicators(.hidden)
            }
        }
        .environment(\.miniBoxBarTooltipSide, .trailing)
        .brightness(0.16)
        .padding(.vertical, metrics.space(collapsed ? 3 : 10))
        .padding(.horizontal, metrics.space(collapsed ? 0 : 6))
        .background(RadarGlass.surface, in: shape)
        .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.5))
        .padding(.leading, metrics.space(collapsed ? 5 : 12))
        .padding(.vertical, metrics.space(14))
        .frame(maxHeight: .infinity, alignment: .top)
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

    /// The AI channel tabs share the lens row while the list is in sight.
    private func showsChannelTabs(split: Bool) -> Bool {
        (selected == nil || split) && !isStage && (!store.items.isEmpty || !store.archivedItems.isEmpty || controller.browsing || !reader.savedTopics.isEmpty)
    }

    /// One calm 40 pt lens row: the views on the left, the AI channels as text tabs, then filter, options and command.
    /// It replaces the old view strip and the AI channel strip, so the chrome above the first card stays under 120 px at 1.25×.
    private func lensRow(width: CGFloat, showsChannels: Bool) -> some View {
        let views = TickerHUDPresentation.allCases.filter { floating || $0 != .bar }
        let tight = width < 440 * metrics.text
        let channelBudget: CGFloat = showsChannels ? 480 * metrics.text : 0
        let toolsBudget = metrics.space(4 * 30 + 48)
        let showsNames = width >= CGFloat(views.count) * (66 * metrics.text) + channelBudget + toolsBudget
        return VStack(spacing: 0) {
            HStack(spacing: tight ? 3 : metrics.space(8)) {
                viewTabs(views, showsNames: showsNames, tight: tight)
                if showsChannels {
                    if !tight { groupDivider }
                    TickerAIChannelTabs(controller: controller, channels: controller.channelSummaries, palette: palette,
                                        compact: width < 1100 || width < 900 * metrics.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
                HStack(spacing: 2) {
                    storyButton
                    if showsChannels { TickerAIChannelFilterButton(filter: $controller.channelFilter, palette: palette) }
                    optionsButton
                    if controller.commandUndo != nil {
                        MiniBoxBarButton(icon: "arrow.uturn.backward", "Desfazer comando", action: controller.undoCommand)
                    }
                    MiniBoxBarButton(icon: "terminal", controller.commandOpen ? "Fechar comando" : "Comando…", isOn: controller.commandOpen) {
                        if controller.commandOpen { controller.closeCommand() } else { controller.openCommand() }
                    }
                }
                .fixedSize()
            }
            .padding(.leading, metrics.space(10)).padding(.trailing, metrics.space(8))
            .frame(maxWidth: .infinity)
            .frame(height: metrics.controlHeight(TickerRadarChrome.lensRowHeight))
            if let hint = controller.hint, selected == nil { hintLine(hint) }
            Rectangle().fill(palette.line).frame(height: TickerRadarChrome.hairline)
        }
    }

    /// Calm segmented tabs. The selected view sits on a raised `#191D26` pill with ink text, never a tinted box.
    private func viewTabs(_ views: [TickerHUDPresentation], showsNames: Bool, tight: Bool) -> some View {
        let pill = RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
        let group = RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous)
        return HStack(spacing: metrics.space(2)) {
            ForEach(Array(views.enumerated()), id: \.element) { index, item in
                let isOn = item == view
                Button {
                    controller.present(item)
                } label: {
                    HStack(spacing: metrics.space(5)) {
                        Image(systemName: item.symbolName).font(.system(size: metrics.icon(12), weight: .semibold))
                            .symbolEffect(.bounce, value: isOn && !reduceMotion)
                        if showsNames {
                            Text(item.title).font(metrics.font(12.5, weight: isOn ? .semibold : .medium)).lineLimit(1).fixedSize()
                        }
                    }
                    .foregroundStyle(isOn ? palette.primaryText : palette.tertiaryText)
                    .padding(.horizontal, tight ? 2 : metrics.space(showsNames ? 10 : 8))
                    .frame(minWidth: tight ? 28 : metrics.controlHeight(28), minHeight: metrics.controlHeight(28))
                    .background {
                        if isOn {
                            pill.fill(palette.raised)
                                .overlay(pill.strokeBorder(LinearGradient(colors: [palette.specular, .clear],
                                                                          startPoint: .top, endPoint: .center), lineWidth: 0.75))
                                .matchedGeometryEffect(id: "view", in: glide)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .miniBoxIconLabel(name: item.title, shortcut: String(index + 1), side: .bottom).accessibilityHint(item.question)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(metrics.space(2))
        .background(Color.white.opacity(0.03), in: group)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: view)
        .fixedSize()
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
                }
                MiniBoxBarButton(icon: "xmark", "Não sugerir mais") { controller.layout.closedHints.insert(hint.id) }
            }
        }
        .font(metrics.font(.callout)).foregroundStyle(palette.primaryText)
        .padding(.leading, metrics.space(16)).padding(.trailing, metrics.space(8)).padding(.vertical, metrics.space(6))
        .background(MiniBoxGlassAwareFill(solid: palette.elevated, glass: RadarGlass.row),
                    in: RoundedRectangle(cornerRadius: vertical ? 14 : 0))
    }

    private static let connectHelp = "Copia uma instrução. Cole na conversa com a IA e ela passa a falar com você aqui"
    private var connectTitle: String { copiedInstruction ? "Copiado. Cole na IA" : "Conectar IA" }

    private func copyInstruction() {
        controller.copyAgentInstruction()
        copiedInstruction = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedInstruction = false
        }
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

    @ViewBuilder private var commandBar: some View {
        if inShell {
            capsule
        } else {
            standaloneCommand
        }
    }

    private var capsule: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let message = controller.voice.state.errorMessage {
                Text(message).foregroundStyle(RadarGlass.amber).padding(6).background(RadarGlass.row, in: Capsule())
            }
            HStack(spacing: metrics.space(8)) {
                MiniBoxBarButton(icon: "terminal", "Comando ou pergunta ao Chat") {
                    controller.openCommand()
                    commandFocused = true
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
                Text("Chat · Auto").font(metrics.font(.callout)).foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 12).frame(minHeight: 30).background(palette.line, in: Capsule()).fixedSize()
                Button(action: controller.sendCommand) {
                    Image(systemName: "arrow.up").font(metrics.font(16, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.Obsidian.darkInk)
                        .frame(width: metrics.controlHeight(34), height: metrics.controlHeight(34))
                        .background(MiniBoxTheme.GlassShell.send, in: Circle())
                }.miniBoxIconLabel(name: "Enviar", shortcut: "Enter")
            }
            .environment(\.miniBoxBarTooltipSide, .top)
            .foregroundStyle(palette.primaryText)
            .padding(13).padding(.leading, 10)
            .background(RadarGlass.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(MiniBoxTheme.GlassShell.composerRim))
            .shadow(color: .black.opacity(0.28), radius: 12, y: 6)
        }.padding(metrics.space(16))
            .padding(.bottom, deck ? 8 : 24)
    }

    private var standaloneCommand: some View {
        VStack(alignment: .leading) {
            HStack {
                TextField("Um comando para o Radar, ou uma pergunta para o Chat…", text: $controller.command)
                    .textFieldStyle(.plain).focused($commandFocused).onSubmit(controller.sendCommand)
                    .onAppear { commandFocused = true }
                MiniBoxBarButton(icon: "arrow.up.circle.fill", "Enviar comando", keycap: "Enter", action: controller.sendCommand)
                MiniBoxBarButton(icon: "xmark", "Fechar comando", action: controller.closeCommand)
            }
            if let message = controller.voice.state.errorMessage { Text(message).foregroundStyle(RadarGlass.amber) }
        }.environment(\.miniBoxBarTooltipSide, .top)
            .padding(metrics.space(12)).background(MiniBoxGlassAwareFill(solid: palette.elevated, glass: RadarGlass.row))
    }

    // MARK: - List and detail

    @ViewBuilder private func content(split: Bool, width: CGFloat) -> some View {
        let available = max(0, width - 10)
        // Leave two readable lines for a long title even with a legacy 24% split.
        let listMinimum = inShell && view == .list ? 266 * metrics.text : 180 * metrics.text
        let queueMin = min(available * 0.34, max(metrics.space(196), listMinimum))
        let detailMin = min(available * 0.65, max(metrics.space(344), 340 * metrics.text))
        let queueWidth = state.listWidth(available: available, minimum: queueMin, otherMinimum: detailMin)
        Group {
            if split, let item = selected {
                HStack(spacing: 0) {
                    overview(width: queueWidth).safeAreaInset(edge: .bottom, spacing: 0) { undoPill }.frame(width: queueWidth)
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
        .clipped()
    }

    @ViewBuilder private func overview(width: CGFloat) -> some View {
        if deck { TickerFocusDeck(controller: controller, palette: palette) }
        else if isStage { stage }
        else if items.isEmpty { empty }
        else {
            ScrollViewReader { proxy in
                switch view {
                case .columns: TickerColumnsView(controller: controller, palette: palette, items: items)
                case .recap: TickerRecapView(controller: controller, palette: palette)
                case .filter: TickerFilterView(controller: controller, palette: palette, items: items)
                default: feed(width: width).onChange(of: state.selectedItemID) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
        }
    }

    private func feed(width: CGFloat) -> some View {
        let rows = controller.feedRows(items)
        let cut = rows.cut
        let grouping = controller.layout.listGrouping
        let compact = inShell && TickerRadarLayout.compactList(width: width, text: metrics.text, wasCompact: compactList)
        let layout: TickerRadarRow.Layout = compact ? .compact : .list(wide: width >= 760 * metrics.text)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: metrics.space(inShell ? 0 : 2)) {
                ForEach(rows.groups) { group in
                    if inShell {
                        if compact, group.id != rows.groups.first?.id { sidebarLine }
                        TickerSectionHeader(title: group.title, closed: controller.layout.isCollapsed(group), compact: compact) {
                            controller.layout.toggle(group)
                        }
                    } else {
                        Text(group.title).font(metrics.font(.caption).weight(.semibold)).foregroundStyle(palette.tertiaryText)
                            .padding(.horizontal, metrics.space(4 + TickerRadarRow.gutterWidth)).padding(.top, metrics.space(10))
                    }
                    if !controller.layout.isCollapsed(group) {
                        ForEach(group.items) { item in
                            let hides = grouping == .agent && group.id != "requests"
                            if inShell {
                                TickerRadarRow(controller: controller, palette: palette, item: item, hidesSource: hides,
                                               layout: layout, readingSpace: reduceMotion || selected != nil ? nil : readingSpace)
                                    .id(item.id)
                            } else { row(item, hidesSource: hides) }
                        }
                    }
                }
                ForEach(rows.daily) { group in
                    DisclosureGroup {
                        ForEach(group.items) { row($0) }
                    } label: {
                        VStack(alignment: .leading, spacing: metrics.space(4)) {
                            Text("Resumo diário · " + group.title + " · \(group.items.count)").font(metrics.font(13, weight: .semibold))
                            Text(group.items.prefix(3).map(controller.line).joined(separator: " · "))
                                .lineLimit(2).font(metrics.font(.caption)).foregroundStyle(palette.secondaryText)
                        }
                    }.padding(metrics.space(10)).background(RadarGlass.row, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                if !cut.isEmpty {
                    if compact { sidebarLine }
                    TickerFilteredSection(controller: controller, palette: palette, items: cut, compact: compact || !inShell, inSidebar: compact)
                }
            }
            .padding(.horizontal, metrics.space(compact ? 7 : inShell ? 24 : 9))
            .padding(.vertical, metrics.space(inShell ? 14 : 9))
        }
        .radarPane(compact)
        .padding(.leading, compact ? 9 : 0)
        .padding(.vertical, compact ? 12 : 0)
        .onChange(of: compact, initial: true) { _, value in compactList = value }
    }

    private var sidebarLine: some View {
        Rectangle().fill(RadarGlass.hairline).frame(height: 0.5)
            .padding(.horizontal, 9).padding(.vertical, 10)
    }

    private func row(_ item: TickerItem, hidesSource: Bool = false) -> some View {
        TickerRadarRow(controller: controller, palette: palette, item: item, hidesSource: hidesSource).id(item.id)
    }

    private var empty: some View {
        VStack(spacing: metrics.space(12)) {
            TickerRadarEmpty(title: state.pinnedFilters.isEmpty && !controller.browsing ? "Nada novo" : "Nada com este filtro")
            if !inShell, state.pinnedFilters.isEmpty && !controller.browsing { TickerPill(title: connectTitle, isPrimary: true, action: copyInstruction).help(Self.connectHelp) }
        }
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
            TickerRadarEmpty(title: "Nenhuma decisão espera você")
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
                              readingSpace: inShell && view == .list && !reduceMotion ? readingSpace : nil)
        }
    }

    private static let talkEnd = "talk"

    private func detail(_ item: TickerItem, draft: TickerDecisionSession.Draft) -> some View {
        let inset = metrics.space(isGlass ? MiniBoxTheme.GlassShell.margin : 18)
        return VStack(spacing: 0) {
            if inShell {
                HStack(spacing: metrics.space(4)) {
                    TickerRadarChrome.backButton(controller)
                        .keyboardShortcut(deck && !controller.hasUnsavedUserDraft ? .cancelAction : nil)
                    Spacer()
                    HStack(spacing: 5) { cardTools }
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(RadarGlass.smoke, in: Capsule())
                        .overlay(Capsule().strokeBorder(RadarGlass.hairline, lineWidth: 0.5))
                }
                .padding(.horizontal, inset).padding(.top, metrics.space(10))
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: metrics.space(inShell ? 8 : 22)) {
                        message(item, proxy: proxy)
                        TickerConversationView(controller: controller, palette: palette, item: item)
                            .padding(.bottom, metrics.space(4)).id(Self.talkEnd)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, inset).padding(.vertical, metrics.space(inShell ? 4 : 10)).frame(maxWidth: .infinity)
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
            if !inShell || !controller.commandOpen {
                TickerDock(controller: controller, palette: palette, item: item, draft: draft)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, inset).padding(.vertical, metrics.space(inShell ? 9 : 12))
                .frame(maxWidth: .infinity)
                .background(MiniBoxGlassAwareFill(solid: palette.elevated))
                .overlay(alignment: .top) { if !isGlass { Rectangle().fill(palette.specular).frame(height: 1) } }
                .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            }
        }
        .radarPane(inShell && view != .paths)
        .padding(.vertical, inShell && view != .paths ? 12 : 0)
        .padding(.trailing, inShell && view != .paths ? 14 : 0)
        .padding(.leading, inShell && view != .paths ? 5 : 0)
    }
}
