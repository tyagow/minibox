import AppKit
import MiniBoxCore
import SwiftUI

struct TickerSurfaceView: View {
    @Bindable var controller: TickerHUDController
    /// The Radar inside the main window shows and hides the floating one.
    var floatingRadar: TickerHUDController?

    var body: some View {
        TickerSurfaceContent(controller: controller, floatingRadar: floatingRadar)
            .miniBoxPinch(store: controller.config.displayScale)
            .miniBoxDisplay(store: controller.config.displayScale, editing: controller.state.isUserEditing,
                            showsToast: controller.place == .floating)
    }
}

/// The frame around every view: the bar, the status, the tools, the view icons and an open message.
private struct TickerSurfaceContent: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var controller: TickerHUDController
    let floatingRadar: TickerHUDController?
    @State private var showArchive = false
    @State private var showOptions = false
    @State private var restoreFailed = false
    @State private var hoveredTool: String?
    @State private var copiedInstruction = false
    @State private var host = TickerHostWindowBox()
    @Namespace private var glide
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var commandFocused: Bool
    private let engine = TickerAILayerEngine.shared

    private var palette: TickerHUDPalette { .init(accent: controller.config.accentSwatch.color) }
    private var floating: Bool { controller.place == .floating }
    private var state: MiniBoxSurfaceState { controller.state }
    private var store: TickerStore { controller.store }
    private var reader: TickerReader { controller.reader }
    private var items: [TickerItem] { controller.frozenItems ?? controller.visibleItems }
    private var selected: TickerItem? { items.first { $0.id == state.selectedItemID } }

    private var view: TickerHUDPresentation { controller.layout.view }
    /// Focus and Paths show one decision. The other views show many messages.
    private var isStage: Bool { view == .focus || view == .paths }
    /// Changes when the stage needs a new decision to show.
    private var stageKey: [String] {
        isStage ? [view.rawValue, controller.visibleItems.first { reader.placement($0) == .needsYou }?.id.uuidString ?? ""] : []
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = floating && proxy.size.height <= TickerHUDPresentation.maxBarHeight
            let split = selected != nil && !isStage && proxy.size.width >= (view == .list ? 640 : 900)
            VStack(spacing: 0) {
                if compact { bar } else {
                    header(split: split)
                    if floating { Rectangle().fill(palette.divider).frame(height: 0.75) }
                    if controller.commandOpen { commandBar }
                    if selected == nil || split || isStage { viewStrip(width: proxy.size.width) }
                    content(split: split, width: proxy.size.width)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .center : .top)
            .background(palette.canvas)
            .clipShape(RoundedRectangle(cornerRadius: floating ? (compact ? 23 : 17) : 0, style: .continuous))
            .overlay {
                if floating {
                    RoundedRectangle(cornerRadius: compact ? 23 : 17, style: .continuous)
                        .strokeBorder(palette.divider, lineWidth: 0.75).allowsHitTesting(false)
                    handles(isBar: compact)
                }
            }
            .onChange(of: metrics, initial: true) { _, value in
                if floating && compact { controller.fitBar(value) }
            }
        }
        .background(TickerHostWindowBinder(box: host))
        .background {
            if floating {
                Button("", action: controller.toggleMaximize).keyboardShortcut("f", modifiers: [.command, .shift])
                    .opacity(0).accessibilityHidden(true)
            }
        }
        .onAppear { if controller.focusedDecision != nil { state.isUserEditing = true } }
        .task(id: stageKey) { if isStage, selected == nil { controller.openNextDecision() } }
        .onReceive(NotificationCenter.default.publisher(for: MiniBoxUnifiedSurfaceBus.stopObserverVoiceNotification)) { note in
            guard note.object == nil || (note.object as? NSWindow) === host.window else { return }
            controller.voice.stopListening(commitFinal: false)
            controller.decisionVoice.stopListening(commitFinal: false)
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

    private func icon(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: metrics.icon(13), weight: .medium))
                .foregroundStyle(palette.secondaryText)
                .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28)).contentShape(Rectangle())
        }.help(help).accessibilityLabel(help)
    }

    // MARK: - Bar

    private var bar: some View {
        let waiting = items.filter { reader.placement($0) == .needsYou }
        let incoming = controller.incomingDecision
        // A question that blocks an agent comes first, then known needs, then a message nobody has read yet.
        let lead = incoming.flatMap { $0.hasPendingInteraction ? $0 : nil } ?? waiting.first ?? incoming
        let answered = lead == nil ? store.items.first { $0.id == controller.answeredID } : nil
        let unread = items.filter { !$0.isRead && reader.placement($0) == .goodToKnow }.count
        return HStack(spacing: metrics.space(9)) {
            if controller.archiveNoticeCount > 0 {
                undoPill
            } else {
                Button {
                    if let item = lead ?? answered { controller.open(item) } else { controller.present(view) }
                } label: {
                    HStack(spacing: metrics.space(9)) {
                        Circle().fill(lead.map { reader.placement($0) == .needsYou || reader.reading(for: $0) == nil } == true ? MiniBoxTheme.signalAmber : MiniBoxTheme.signalGreen)
                            .frame(width: metrics.icon(8), height: metrics.icon(8))
                        if let item = lead ?? answered {
                            Text(item.source).foregroundStyle(palette.secondaryText).lineLimit(1).fixedSize()
                            Text(answered != nil ? TickerAILayerEngine.statusLabel(for: item) : controller.news(item) ?? controller.line(item)).lineLimit(1)
                        } else {
                            Text(unread == 0 ? "Tudo em dia" : "Tudo em dia · \(unread) para saber")
                                .foregroundStyle(palette.secondaryText).lineLimit(1)
                        }
                    }.contentShape(Rectangle())
                }
                .font(metrics.font(14, weight: .semibold)).help(lead?.text ?? "Abrir o Radar")
            }
            Spacer(minLength: 0)
            if let lead, controller.archiveNoticeCount == 0 { TickerQuickAnswers(controller: controller, item: lead) }
            if waiting.count > 1 {
                Text("+\(waiting.count - 1)").monospacedDigit().foregroundStyle(palette.secondaryText).help("Outras esperando você")
            }
            if floating {
                icon(controller.presentationMode.mode.symbolName, controller.presentationMode.mode.toggleLabel) {
                    controller.togglePresentationMode()
                }
            }
            icon("chevron.down", "Abrir o Radar") { controller.present(view) }
            if floating { icon("xmark", "Esconder") { controller.hideHUD() } }
        }
        .padding(.leading, metrics.space(16)).padding(.trailing, metrics.space(8))
        .frame(maxWidth: .infinity).frame(height: metrics.controlHeight(42))
        .foregroundStyle(palette.primaryText)
        .miniBoxWindowDragHandle()
    }

    // MARK: - Header

    @ViewBuilder private func header(split: Bool) -> some View {
        let isCard = selected != nil && !split && !isStage
        let count = items.filter { reader.placement($0) == .needsYou }.count
        Group {
            if floating { floatingHeader(isCard: isCard, count: count) } else { placeBar(isCard: isCard, count: count) }
        }.zIndex(1)
    }

    private func floatingHeader(isCard: Bool, count: Int) -> some View {
        HStack(spacing: metrics.space(8)) {
            if controller.showingOutside || isCard {
                icon("chevron.backward", "Voltar à lista", action: controller.closeDetail)
            }
            if !isCard {
                Image(systemName: "dot.scope").font(.system(size: metrics.icon(16), weight: .semibold)).foregroundStyle(TickerTheme.radar)
                    .symbolEffect(.bounce, value: reduceMotion ? 0 : count).accessibilityHidden(true)
            }
            Text(count == 0 ? "Tudo em dia" : TickerPlacement.needsYou.label(count))
                .font(metrics.font(14, weight: .semibold)).foregroundStyle(palette.primaryText).lineLimit(1)
            notices
            Spacer(minLength: 0)
            if let selected {
                icon("archivebox", "Arquivar card (E)") {
                    controller.archiveItem(selected)
                }
                icon("rectangle.expand.vertical", "Abrir em Teatro Adaptativo (⌘⇧T)") {
                    TickerTheaterWindowController.shared.open(item: selected, controller: controller)
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
            }
            if !isCard { listTools }
            icon(controller.isMaximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                 controller.isMaximized ? "Tamanho anterior (⌘⇧F)" : "Maximizar (⌘⇧F)", action: controller.toggleMaximize)
            icon(controller.presentationMode.mode.symbolName, controller.presentationMode.mode.toggleLabel) {
                controller.togglePresentationMode()
            }
            icon("chevron.up", "Recolher para a barra", action: controller.collapse)
            icon("xmark", "Esconder") { controller.hideHUD() }
        }
        .padding(.leading, metrics.space(16)).padding(.trailing, metrics.space(8))
        .frame(maxWidth: .infinity).frame(height: metrics.controlHeight(44))
        .miniBoxWindowDragHandle()
    }

    /// In the main window this header is the bar of the window.
    private func placeBar(isCard: Bool, count: Int) -> some View {
        let phrase = count == 0 ? "as IAs chamam você" : TickerPlacement.needsYou.label(count)
        let back: (() -> Void)? = controller.showingOutside || isCard ? { controller.closeDetail() } : nil
        return MiniBoxPlaceBar(symbol: "dot.radiowaves.left.and.right", name: "Radar", phrase: phrase, color: TickerTheme.radar,
                               isCalling: count > 0, onBack: back) {
            HStack(spacing: metrics.space(8)) {
                notices
                if let selected {
                    MiniBoxBarButton("Arquivar", symbol: "archivebox", help: "Arquivar card (E)", color: palette.secondaryText) {
                        controller.archiveItem(selected)
                    }
                    MiniBoxBarButton("Teatro", symbol: "rectangle.expand.vertical", help: "Abrir em Teatro Adaptativo (⌘⇧T)", color: MiniBoxTheme.signalGreen) {
                        TickerTheaterWindowController.shared.open(item: selected, controller: controller)
                    }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                }
                if !isCard { listTools }
                if let win = host.window {
                    MiniBoxBarButton("Maximizar", symbol: "arrow.up.left.and.arrow.down.right", help: "Maximizar janela do MiniBox", color: palette.secondaryText) {
                        win.zoom(nil)
                    }
                }
                floatButton
            }
        }
    }

    @ViewBuilder private var floatButton: some View {
        if let floatingRadar {
            let isOut = controller.config.isHUDVisible
            let help = isOut ? "Esconder a janela flutuante" : "Mostrar também sobre os outros apps"
            MiniBoxBarButton("Flutuar", symbol: isOut ? "pip.fill" : "pip", help: help, color: TickerTheme.radar, isOn: isOut) {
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
            chip(filter.label + "  ×", help: "Tirar o filtro") {
                controller.changeFilters(state.pinnedFilters.filter { $0 != filter })
            }
        }
        if outside > 0 { chip("+\(outside) fora do filtro", help: "Ver decisões fora do filtro", action: controller.revealOutside) }
        if let item = controller.incomingDecision, selected != nil, !isStage {
            chip("Nova de \(item.source)", help: "Abrir") { controller.open(item) }
        } else if fresh > 0, !isStage {
            chip(fresh == 1 ? "1 nova" : "\(fresh) novas", help: "Atualizar a lista", action: controller.closeDetail)
        }
    }

    @ViewBuilder private var listTools: some View {
        // An empty list already offers the same button in the middle.
        let offersConnect = !(items.isEmpty && state.pinnedFilters.isEmpty)
        let all = (offersConnect ? [connectTool] : []) + tools + (floatingRadar == nil ? [] : [silenceTool])
        MiniBoxToolDock(groups: [all], hovered: $hoveredTool, size: floating ? 28 : 32, isFramed: false, labelEdge: .bottom)
            .popover(isPresented: $showArchive) { archiveDrawer }
        Menu { menu } label: { Image(systemName: "ellipsis").font(.system(size: metrics.icon(13), weight: .semibold)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Mais")
    }

    private var silenceTool: MiniBoxDockItem {
        let isSilent = controller.urgency.dndEnabled
        return MiniBoxDockItem(id: "silence", symbol: isSilent ? "bell.slash.fill" : "bell", title: isSilent ? "Em silêncio" : "Silenciar",
                               color: MiniBoxTheme.signalAmber, isOn: isSilent) { controller.urgency.dndEnabled.toggle() }
    }

    /// Every view is in sight, with its name. A thin window keeps the icons.
    private func viewStrip(width: CGFloat) -> some View {
        let views = TickerHUDPresentation.allCases.filter { floating || $0 != .bar }
        let showsNames = width >= CGFloat(views.count) * (metrics.space(6) + 50 * metrics.text) + metrics.space(56)
        return VStack(spacing: 0) {
            HStack(spacing: metrics.space(2)) {
                ForEach(Array(views.enumerated()), id: \.element) { index, item in
                    let isOn = item == view
                    Button {
                        controller.closeDetail()
                        controller.present(item)
                    } label: {
                        VStack(spacing: metrics.space(3)) {
                            Image(systemName: item.symbolName).font(.system(size: metrics.icon(14), weight: .semibold))
                                .symbolEffect(.bounce, value: isOn && !reduceMotion)
                                .frame(height: metrics.icon(17))
                            if showsNames { Text(item.title).font(metrics.font(11, weight: .semibold)).lineLimit(1).fixedSize() }
                        }
                        .foregroundStyle(isOn ? TickerTheme.radar : palette.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(showsNames ? 42 : 30))
                        .background {
                            if isOn {
                                RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous).fill(TickerTheme.radar.opacity(0.14))
                                    .matchedGeometryEffect(id: "view", in: glide)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .help("\(item.question) (\(index + 1))").accessibilityLabel(item.title).accessibilityHint(item.question)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
                icon("slider.horizontal.3", "Personalizar") { showOptions = true }
                    .popover(isPresented: $showOptions) { TickerRadarOptions(controller: controller) }
            }
            .frame(maxWidth: 780)
            .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(4))
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: view)
            if let hint = controller.hint, selected == nil { hintLine(hint) }
            Rectangle().fill(palette.divider).frame(height: 0.75)
        }
    }

    private func hintLine(_ hint: TickerRadarHint) -> some View {
        HStack(spacing: metrics.space(10)) {
            Image(systemName: hint.view.symbolName).foregroundStyle(TickerTheme.radar)
            Text(hint.text).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            TickerPill(title: "Ver") {
                controller.layout.closedHints.insert(hint.id)
                controller.present(hint.view)
            }
            icon("xmark", "Não sugerir mais") { controller.layout.closedHints.insert(hint.id) }
        }
        .font(metrics.font(.callout)).foregroundStyle(palette.primaryText)
        .padding(.leading, metrics.space(16)).padding(.trailing, metrics.space(8)).padding(.vertical, metrics.space(6))
        .background(TickerTheme.radar.opacity(0.08))
    }

    /// What the user reaches for stays in sight. The menu keeps only rare options.
    private var tools: [MiniBoxDockItem] {
        let onlyPending = state.pinnedFilters == [.pending]
        let archived = store.archivedItems.count
        return [
            MiniBoxDockItem(id: "pending", symbol: "hand.raised", title: "Só decisões", color: MiniBoxTheme.signalAmber,
                            isOn: onlyPending) { controller.changeFilters(onlyPending ? [] : [.pending]) },
            MiniBoxDockItem(id: "dictate", symbol: "mic", title: "Ditar", color: MiniBoxTheme.signalGreen,
                            isOn: controller.voice.state.isListening, action: controller.toggleVoice),
            MiniBoxDockItem(id: "archive", symbol: "archivebox", title: "Arquivadas", hint: archived == 0 ? "" : "\(archived)",
                            isOn: showArchive) { restoreFailed = false; showArchive = true }
        ]
    }

    private static let connectHelp = "Copia uma instrução. Cole na conversa com a IA e ela passa a falar com você aqui"
    private var connectTitle: String { copiedInstruction ? "Copiado. Cole na IA" : "Conectar IA" }

    private var connectTool: MiniBoxDockItem {
        MiniBoxDockItem(id: "connect", symbol: copiedInstruction ? "checkmark" : "person.wave.2", title: connectTitle,
                        color: MiniBoxTheme.signalGreen, isOn: copiedInstruction, action: copyInstruction)
    }

    private func copyInstruction() {
        controller.copyAgentInstruction()
        copiedInstruction = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedInstruction = false
        }
    }

    private func chip(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(metrics.font(.caption).weight(.semibold)).lineLimit(1)
                .padding(.horizontal, metrics.space(8)).frame(minHeight: metrics.controlHeight(22))
                .foregroundStyle(MiniBoxTheme.signalAmber)
                .background(MiniBoxTheme.signalAmber.opacity(0.13), in: Capsule()).contentShape(Capsule())
        }.help(help)
    }

    @ViewBuilder private var menu: some View {
        let active = store.activeItems
        Menu("Por origem") { filterButtons(Set(active.map(\.source)).sorted().map(MiniBoxSurfaceFilter.source)) }
        Menu("Por canal") { filterButtons(Set(active.map(\.channel)).sorted().map(MiniBoxSurfaceFilter.channel)) }
        Divider()
        let done = active.filter { !$0.hasPendingInteraction }.count
        Button("Arquivar tudo que não espera resposta (\(done))") { controller.archiveCompleted() }.disabled(done == 0)
        Divider()
        Button("Comando…", action: controller.openCommand)
        if controller.commandUndo != nil { Button("Desfazer comando", action: controller.undoCommand) }
        Divider()
        if let selected { Button("Perguntar ao Chat sobre esta mensagem") { openTickerItemInPiQuickChat(selected) } }
        if floating {
            Button(controller.isMaximized ? "Tamanho anterior (⌘⇧F)" : "Maximizar (⌘⇧F)", action: controller.toggleMaximize)
        }
    }

    private func filterButtons(_ filters: [MiniBoxSurfaceFilter]) -> some View {
        ForEach(filters, id: \.self) { filter in
            Button(filter.label) { controller.changeFilters([filter]) }
        }
    }

    private var archiveDrawer: some View {
        MiniBoxPopoverShell(size: .compact) {
            MiniBoxPopoverHeader(icon: "archivebox", accent: .mint, title: "Arquivadas",
                                 subtitle: "Mais recentes primeiro", badge: "\(store.archivedItems.count)")
            if store.archivedItems.isEmpty { Text("Nenhuma mensagem arquivada.").foregroundStyle(.secondary) }
            if restoreFailed {
                Text(store.lastPersistenceError ?? "Fila cheia. Arquive uma mensagem antes de restaurar.").foregroundStyle(.orange)
            }
            ForEach(store.archivedItems) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.source).font(metrics.font(.caption)).foregroundStyle(.secondary)
                        Text(item.text).lineLimit(2).help(item.text)
                    }
                    Spacer()
                    Button("Restaurar") {
                        restoreFailed = !controller.restoreArchive([item.id])
                        if store.archivedItems.isEmpty { showArchive = false }
                    }.controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder private var undoPill: some View {
        let count = controller.archiveNoticeCount
        if count > 0 {
            Button {
                if !controller.undoArchive() { restoreFailed = true; showArchive = true }
            } label: {
                HStack(spacing: metrics.space(6)) {
                    Text(count == 1 ? "Arquivada" : "\(count) arquivadas")
                    Text("Desfazer").bold().foregroundStyle(.mint)
                }
                .font(metrics.font(.callout)).lineLimit(1)
                .padding(.horizontal, metrics.space(12)).frame(minHeight: metrics.controlHeight(28))
                .background(palette.card, in: Capsule()).overlay(Capsule().strokeBorder(palette.divider))
            }.help("Desfazer (⌘Z)").padding(.vertical, metrics.space(4))
        }
    }

    private var commandBar: some View {
        VStack(alignment: .leading) {
            HStack {
                TextField("Um comando para o Radar, ou uma pergunta para o Chat…", text: $controller.command)
                    .textFieldStyle(.plain).focused($commandFocused).onSubmit(controller.sendCommand)
                    .onAppear { commandFocused = true }
                Button(action: controller.sendCommand) { Image(systemName: "arrow.up.circle.fill").foregroundStyle(.mint) }
                Button(action: controller.closeCommand) { Image(systemName: "xmark") }
            }
            if let message = controller.voice.state.errorMessage { Text(message).foregroundStyle(.orange) }
        }.padding(metrics.space(12)).background(palette.card)
    }

    // MARK: - List and detail

    @ViewBuilder private func content(split: Bool, width: CGFloat) -> some View {
        let available = max(0, width - 10)
        let queueMin = min(available * 0.34, max(metrics.space(196), 180 * metrics.text))
        let detailMin = min(available * 0.65, max(metrics.space(344), 340 * metrics.text))
        let queueWidth = state.listWidth(available: available, minimum: queueMin, otherMinimum: detailMin)
        Group {
            if split, let item = selected {
                HStack(spacing: 0) {
                    overview.safeAreaInset(edge: .bottom, spacing: 0) { undoPill }.frame(width: queueWidth)
                    MiniBoxSplitDivider(state: state, available: available, minimum: queueMin, otherMinimum: detailMin)
                    opened(item)
                }
            } else {
                // The card rises over the list, and goes back up to where its answer stays.
                ZStack {
                    if isStage || selected == nil {
                        overview.safeAreaInset(edge: .bottom, spacing: 0) { undoPill }.transition(.opacity)
                    }
                    if let item = selected, !isStage {
                        opened(item).safeAreaInset(edge: .bottom, spacing: 0) { undoPill }
                            .background(palette.canvas)
                            .transition(reduceMotion ? .opacity : .asymmetric(
                                insertion: .offset(y: 26).combined(with: .opacity),
                                removal: .scale(scale: 0.86, anchor: .top).combined(with: .offset(y: -34)).combined(with: .opacity)))
                    }
                }
                .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.34, dampingFraction: 0.86), value: state.selectedItemID)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    @ViewBuilder private var overview: some View {
        if isStage { stage }
        else if items.isEmpty { empty }
        else {
            ScrollViewReader { proxy in
                switch view {
                case .columns: TickerColumnsView(controller: controller, palette: palette, items: items)
                case .recap: TickerRecapView(controller: controller, palette: palette)
                case .filter: TickerFilterView(controller: controller, palette: palette, items: items)
                default: feed.onChange(of: state.selectedItemID) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
        }
    }

    private var feed: some View {
        let told = items.filter { reader.placement($0) != .filtered }
        let cut = items.filter { reader.placement($0) == .filtered }
        let grouping = controller.layout.listGrouping
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: metrics.space(3)) {
                ForEach(controller.groups(by: grouping, told)) { group in
                    Text(group.title).font(metrics.font(.caption).weight(.semibold)).foregroundStyle(palette.tertiaryText)
                        .padding(.horizontal, metrics.space(11)).padding(.top, metrics.space(8))
                    ForEach(group.items) { row($0, hidesSource: grouping == .agent) }
                }
                if !cut.isEmpty { TickerCutLine(controller: controller, palette: palette, items: cut) }
                if controller.showFiltered { ForEach(cut) { row($0) } }
            }.padding(metrics.space(9))
        }
    }

    private func row(_ item: TickerItem, hidesSource: Bool = false) -> some View {
        TickerRadarRow(controller: controller, palette: palette, item: item, hidesSource: hidesSource).id(item.id)
    }

    private var empty: some View {
        VStack(spacing: metrics.space(12)) {
            Text(state.pinnedFilters.isEmpty ? "Nenhuma mensagem." : "Nada com este filtro.").foregroundStyle(palette.tertiaryText)
            if state.pinnedFilters.isEmpty { TickerPill(title: connectTitle, isPrimary: true, action: copyInstruction).help(Self.connectHelp) }
        }
        .padding(.top, metrics.space(60)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// One decision fills the window. Its answers stay at the bottom, always in the same place.
    @ViewBuilder private var stage: some View {
        if let item = selected {
            VStack(spacing: 0) {
                TickerDecisionBar(controller: controller, palette: palette, item: item)
                opened(item)
            }
        } else {
            VStack(spacing: metrics.space(12)) {
                Image(systemName: "checkmark.circle").font(.system(size: metrics.icon(34), weight: .light))
                    .foregroundStyle(MiniBoxTheme.signalGreen)
                Text("Nenhuma decisão espera você").font(metrics.font(18, weight: .bold)).foregroundStyle(palette.primaryText)
                Text("A próxima aparece aqui.").foregroundStyle(palette.tertiaryText)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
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

    @ViewBuilder private func message(_ item: TickerItem) -> some View {
        if view == .paths, item.hasPendingInteraction { TickerPathsView(controller: controller, palette: palette, item: item) }
        else { TickerReadingView(item: item, controller: controller, palette: palette) }
    }

    private static let talkEnd = "talk"

    private func detail(_ item: TickerItem, draft: TickerDecisionSession.Draft) -> some View {
        let inset = metrics.space(18)
        let columnMaxWidth: CGFloat = item.visual?.visualMock != nil ? 1040 : (item.interaction?.decisionSheet != nil ? 880 : 760)
        return VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: metrics.space(22)) {
                        message(item)
                        TickerConversationView(controller: controller, palette: palette, item: item)
                            .padding(.bottom, metrics.space(4)).id(Self.talkEnd)
                    }
                    .frame(maxWidth: columnMaxWidth, alignment: .leading)
                    .padding(inset).frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                // A new reading changes the height above the conversation, so it moves the newest line too.
                .task(id: "\(controller.talkSize(item))\(reader.reading(for: item)?.sentence ?? "")") {
                    guard controller.talkSize(item) > 0 else { return }
                    // The dock and the window change height with the same event. Scroll when both are in place.
                    for wait in [60, 320] {
                        try? await Task.sleep(for: .milliseconds(wait))
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(Self.talkEnd, anchor: .bottom)
                    }
                }
            }
            TickerDock(controller: controller, palette: palette, item: item, draft: draft)
                .frame(maxWidth: 760, alignment: .leading)
                .padding(.horizontal, inset).padding(.vertical, metrics.space(12))
                .frame(maxWidth: .infinity)
                .background(palette.card)
                .overlay(alignment: .top) { Rectangle().fill(palette.divider).frame(height: 0.75) }
                .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
        }
    }
}
