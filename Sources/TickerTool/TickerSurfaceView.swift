import AppKit
import MiniBoxCore
import SwiftUI

struct TickerSurfaceView: View {
    @Bindable var controller: TickerHUDController
    let floating: Bool

    var body: some View {
        TickerSurfaceContent(controller: controller, floating: floating)
            .miniBoxPinch(store: controller.config.displayScale)
            .miniBoxDisplay(store: controller.config.displayScale, editing: controller.state.isUserEditing,
                            showsToast: floating)
    }
}

/// Switches the window between its two states, from the Hub.
struct TickerPresentationPicker: View {
    let controller: TickerHUDController

    var body: some View {
        HStack(spacing: 2) {
            ForEach(TickerHUDPresentation.allCases) { presentation in
                let selected = controller.isVisible && TickerHUDPresentation(height: controller.state.height) == presentation
                Button { controller.present(presentation) } label: {
                    Label(presentation.title, systemImage: presentation.symbolName)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(.primary.opacity(selected ? 0.16 : 0), in: Capsule())
                        .contentShape(Capsule())
                }.accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .medium))
        .fixedSize()
        .padding(3).background(.primary.opacity(0.07), in: Capsule())
    }
}

/// Bar: one line and its answer. Inbox: what needs the user, what is good to know, and one line for the rest.
private struct TickerSurfaceContent: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var controller: TickerHUDController
    let floating: Bool
    @State private var hovered: UUID?
    @State private var showArchive = false
    @State private var restoreFailed = false
    @State private var hoveredTool: String?
    @State private var copiedInstruction = false
    @State private var host = TickerHostWindowBox()
    @FocusState private var commandFocused: Bool
    private let engine = TickerAILayerEngine.shared

    private var palette: TickerHUDPalette { .init(accent: controller.config.accentSwatch.color) }
    private var bus: MiniBoxUnifiedSurfaceBus { controller.bus }
    private var state: MiniBoxSurfaceState { controller.state }
    private var store: TickerStore { controller.store }
    private var reader: TickerReader { controller.reader }
    private var items: [TickerItem] { controller.frozenItems ?? controller.visibleItems }
    private var selected: TickerItem? { items.first { $0.id == state.selectedItemID } }

    var body: some View {
        GeometryReader { proxy in
            let depth = MiniBoxSurfaceState.depth(width: proxy.size.width, height: proxy.size.height)
            let compact = depth == .whisper
            let split = depth == .wideSplit && selected != nil
            VStack(spacing: 0) {
                if compact { bar } else {
                    header(split: split)
                    Rectangle().fill(palette.divider).frame(height: 0.75)
                    if controller.commandOpen { commandBar }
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
                    handles
                }
            }
            .onChange(of: proxy.size, initial: true) { _, size in
                state.width = size.width
                state.height = size.height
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
        .onReceive(NotificationCenter.default.publisher(for: MiniBoxUnifiedSurfaceBus.stopObserverVoiceNotification)) { note in
            guard note.object == nil || (note.object as? NSWindow) === host.window, !floating, !state.detached else { return }
            controller.voice.stopListening(commitFinal: false)
            controller.decisionVoice.stopListening(commitFinal: false)
        }
        .onDisappear { if !floating && !state.detached { controller.endEditing() } }
        .environment(\.colorScheme, .dark)
        .buttonStyle(.plain)
        .font(metrics.font(12, weight: .medium))
    }

    @ViewBuilder private var handles: some View {
        ForEach([TickerResizeHandleKind.leading, .trailing, .top, .bottom, .bottomLeading, .bottomTrailing], id: \.self) { edge in
            let side = edge == .leading || edge == .trailing
            let horizontal = edge == .bottom || edge == .top
            TickerSurfaceResizeHandle(handle: edge, onBegin: controller.beginGesture, onEnd: controller.finishGesture)
                .frame(width: horizontal ? nil : (side ? 6 : 15), height: side ? nil : (horizontal ? 6 : 15))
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
                    if let item = lead ?? answered { controller.open(item) } else { controller.present(.inbox) }
                } label: {
                    HStack(spacing: metrics.space(9)) {
                        Circle().fill(lead.map { reader.placement($0) == .needsYou || reader.reading(for: $0) == nil } == true ? MiniBoxTheme.signalAmber : MiniBoxTheme.signalGreen)
                            .frame(width: metrics.icon(8), height: metrics.icon(8))
                        if let item = lead ?? answered {
                            Text(item.source).foregroundStyle(palette.secondaryText).lineLimit(1).fixedSize()
                            Text(answered != nil ? TickerAILayerEngine.statusLabel(for: item) : line(item)).lineLimit(1)
                        } else {
                            Text(unread == 0 ? "Tudo em dia" : "Tudo em dia · \(unread) para saber")
                                .foregroundStyle(palette.secondaryText).lineLimit(1)
                        }
                    }.contentShape(Rectangle())
                }
                .font(metrics.font(14, weight: .semibold)).help(lead?.text ?? "Abrir Inbox")
            }
            Spacer(minLength: 0)
            if let lead, controller.archiveNoticeCount == 0 { quickButtons(lead) }
            if waiting.count > 1 {
                Text("+\(waiting.count - 1)").monospacedDigit().foregroundStyle(palette.secondaryText).help("Outras esperando você")
            }
            if lead == nil, controller.archiveNoticeCount == 0 {
                connectButton
            }
            icon("chevron.down", "Abrir Inbox") { controller.present(.inbox) }
            if floating { icon("xmark", "Esconder") { controller.hideHUD() } }
        }
        .padding(.leading, metrics.space(16)).padding(.trailing, metrics.space(8))
        .frame(maxWidth: .infinity).frame(height: metrics.controlHeight(42))
        .foregroundStyle(palette.primaryText)
        .miniBoxWindowDragHandle()
    }

    /// A question stays in the sender's words. News is told by the reading.
    private func line(_ item: TickerItem) -> String {
        item.hasPendingInteraction ? engine.cleanLayer1Title(for: item)
            : reader.reading(for: item)?.sentence ?? engine.cleanLayer1Title(for: item)
    }

    /// One click answers only a simple question that the reading understood and found complete.
    @ViewBuilder private func quickButtons(_ item: TickerItem) -> some View {
        if item.hasPendingInteraction, item.streamID == nil {
            let actions = quickActions(item)
            if actions.isEmpty {
                pill("Responder", primary: true) { controller.open(item) }
            } else {
                ForEach(actions) { action in
                    pill(action.label, primary: action.id == actions[0].id) {
                        let draft = store.decisions.draft(for: item)
                        if case .committed = store.decisions.commit(draft, actionID: action.id, explicitClick: true, store: store) {
                            controller.didRespond(to: item.id)
                        } else { controller.open(item) }
                    }
                }
            }
        }
    }

    private func quickActions(_ item: TickerItem) -> [TickerCardAction] {
        let draft = store.decisions.draft(for: item)
        guard let interaction = item.interaction, interaction.blocks.isEmpty, interaction.input == nil,
              (1...2).contains(interaction.actions.count),
              !interaction.actions.contains(where: { $0.requiresInput || TickerProtocolContract.isRisky($0) }),
              let reading = reader.reading(for: item), reading.missing.isEmpty, !reading.isPartial,
              !draft.hasUnconfirmedObserverDraft, draft.inputText.isEmpty else { return [] }
        return interaction.actions
    }

    private func pill(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        let token = MiniBoxTheme.actionToken(for: .primaryMint)
        return Button(action: action) {
            Text(title).font(metrics.font(.callout).weight(.semibold)).lineLimit(1)
                .padding(.horizontal, metrics.space(12)).frame(minHeight: metrics.controlHeight(28))
                .foregroundStyle(primary ? token.foregroundColor : palette.primaryText)
                .background(primary ? token.backgroundColor : .white.opacity(0.1), in: Capsule()).contentShape(Capsule())
        }.fixedSize()
    }

    // MARK: - Inbox header

    private func header(split: Bool) -> some View {
        // An empty list already offers the same button in the middle.
        let offersConnect = !(items.isEmpty && state.pinnedFilters.isEmpty)
        return ViewThatFits(in: .horizontal) {
            if offersConnect { headerRow(split: split, isNamed: true, tools: tools) }
            headerRow(split: split, isNamed: false, tools: offersConnect ? [connectTool] + tools : tools)
        }
        .frame(maxWidth: .infinity).frame(height: metrics.controlHeight(44))
        .miniBoxWindowDragHandle()
        .zIndex(1)
    }

    private func headerRow(split: Bool, isNamed: Bool, tools: [MiniBoxDockItem]) -> some View {
        let count = items.filter { reader.placement($0) == .needsYou }.count
        let outside = controller.outside.count
        let fresh = controller.frozenItems.map { frozen in
            let known = Set(frozen.map(\.id))
            return controller.visibleItems.filter { !known.contains($0.id) && !$0.isRead && reader.placement($0) != .filtered }.count
        } ?? 0
        return HStack(spacing: metrics.space(8)) {
            if controller.showingOutside || (selected != nil && !split) {
                icon("chevron.backward", "Voltar à lista", action: controller.closeDetail)
            }
            Text(count == 0 ? "Tudo em dia" : count == 1 ? "1 precisa de você" : "\(count) precisam de você")
                .font(metrics.font(14, weight: .semibold)).foregroundStyle(palette.primaryText).lineLimit(1)
            ForEach(state.pinnedFilters, id: \.self) { filter in
                chip(filter.label + "  ×", help: "Tirar o filtro") {
                    controller.changeFilters(state.pinnedFilters.filter { $0 != filter })
                }
            }
            if outside > 0 { chip("+\(outside) fora do filtro", help: "Ver decisões fora do filtro", action: controller.revealOutside) }
            if let item = controller.incomingDecision, selected != nil {
                chip("Nova de \(item.source)", help: "Abrir") { controller.open(item) }
            } else if fresh > 0 {
                chip(fresh == 1 ? "1 nova" : "\(fresh) novas", help: "Atualizar a lista", action: controller.closeDetail)
            }
            Spacer(minLength: 0)
            if isNamed { connectButton }
            MiniBoxToolDock(groups: [tools], hovered: $hoveredTool, size: 28, isFramed: false, labelEdge: .bottom)
                .popover(isPresented: $showArchive) { archiveDrawer }
            Menu { menu } label: { Image(systemName: "ellipsis").font(.system(size: metrics.icon(13), weight: .semibold)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Mais")
            if floating {
                icon("chevron.up", "Recolher para a Barra") {
                    controller.closeDetail()
                    controller.present(.bar)
                }
                icon("xmark", "Esconder") { controller.hideHUD() }
            }
        }
        .padding(.leading, metrics.space(16)).padding(.trailing, metrics.space(8))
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

    /// The name stays visible: an icon alone did not say that this connects an AI.
    private var connectButton: some View {
        pill(connectTitle, primary: false, action: copyInstruction).help(Self.connectHelp)
    }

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
        if let selected { Button("Levar esta mensagem ao Prism") { openTickerItemInPiQuickChat(selected) } }
        if floating {
            if bus.isPrismAvailable && bus.bridge != nil { Button("Pôr ao lado do Prism") { bus.dock() } }
            Button(controller.isMaximized ? "Tamanho anterior (⌘⇧F)" : "Maximizar (⌘⇧F)", action: controller.toggleMaximize)
        }
        let scale = controller.config.displayScale
        Button("Texto maior (⌘+)") { scale.set(readingScale: scale.metrics.text + 0.1) }
        Button("Texto menor (⌘−)") { scale.set(readingScale: scale.metrics.text - 0.1) }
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
                TextField("Comando ou pergunta ao Prism…", text: $controller.command)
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
        let queueWidth = state.paneWidth(.queue, available: available, minimum: queueMin, otherMinimum: detailMin)
        HStack(spacing: 0) {
            if split || selected == nil {
                feed.safeAreaInset(edge: .bottom, spacing: 0) { undoPill }.frame(width: split ? queueWidth : nil)
            }
            if split {
                MiniBoxSplitDivider(state: state, split: .queue, available: available, minimum: queueMin, otherMinimum: detailMin)
            }
            if let item = selected {
                let draft = store.decisions.draft(for: item)
                let stale = draft.isSuperseded && item.hasPendingInteraction
                VStack(spacing: 0) {
                    if stale {
                        pill("A pergunta mudou · Recarregar", primary: true) { controller.open(item) }.padding(metrics.space(10))
                    }
                    detail(item, draft: draft).disabled(stale)
                        .safeAreaInset(edge: .bottom, spacing: 0) { if !split { undoPill } }
                }.id(item.id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var feed: some View {
        let groups = Dictionary(grouping: items, by: reader.placement)
        let filtered = groups[.filtered] ?? []
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: metrics.space(3)) {
                    section("Precisa de você", groups[.needsYou] ?? [])
                    section("Vale saber", groups[.goodToKnow] ?? [])
                    if !filtered.isEmpty { filteredLine(filtered) }
                    if controller.showFiltered { ForEach(filtered) { row($0).id($0.id) } }
                    if items.isEmpty {
                        Text(state.pinnedFilters.isEmpty ? "Nenhuma mensagem." : "Nada com este filtro.")
                            .foregroundStyle(palette.tertiaryText).frame(maxWidth: .infinity).padding(.top, metrics.space(60))
                        if state.pinnedFilters.isEmpty {
                            pill(connectTitle, primary: true, action: copyInstruction).help(Self.connectHelp)
                                .frame(maxWidth: .infinity).padding(.top, metrics.space(12))
                        }
                    }
                }.padding(metrics.space(9))
            }
            .onChange(of: state.selectedItemID) { _, id in if let id { proxy.scrollTo(id) } }
        }
    }

    @ViewBuilder private func section(_ title: String, _ rows: [TickerItem]) -> some View {
        if !rows.isEmpty {
            Text(title).font(metrics.font(.caption).weight(.semibold)).foregroundStyle(palette.tertiaryText)
                .padding(.horizontal, metrics.space(11)).padding(.top, metrics.space(8))
            ForEach(rows) { row($0).id($0.id) }
        }
    }

    /// The filter is honest: it says how much it hid, and how much of that the senders called urgent.
    private func filteredLine(_ rows: [TickerItem]) -> some View {
        let urgent = rows.filter { $0.priority != .normal }.count
        let count = rows.count == 1 ? "1 filtrada" : "\(rows.count) filtradas"
        return Button { controller.showFiltered.toggle() } label: {
            HStack(spacing: metrics.space(6)) {
                Image(systemName: controller.showFiltered ? "chevron.down" : "chevron.right").imageScale(.small)
                Text(urgent == 0 ? count : count + " · \(urgent) " + (urgent == 1 ? "dizia ser urgente" : "diziam ser urgentes"))
                Spacer(minLength: 0)
            }
            .font(metrics.font(.callout)).foregroundStyle(palette.secondaryText)
            .padding(.horizontal, metrics.space(11)).padding(.vertical, metrics.space(10)).contentShape(Rectangle())
        }
    }

    private func row(_ item: TickerItem) -> some View {
        let reading = reader.reading(for: item)
        let place = reader.placement(item)
        let needs = place == .needsYou
        let current = store.items.first { $0.id == item.id } ?? item
        let active = state.selectedItemID == item.id
        let strong = needs || (!current.isRead && place != .filtered)
        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            HStack(alignment: .top, spacing: metrics.space(6)) {
                Text(line(item))
                    .font(metrics.font(14, weight: strong ? .semibold : .regular, design: controller.config.fontStyle.fontDesign))
                    .foregroundStyle(strong || active ? palette.primaryText : palette.secondaryText)
                    .lineLimit(3).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                if hovered == item.id { icon("archivebox", "Arquivar (E)") { controller.archiveItem(item) } }
            }
            if item.hasPendingInteraction {
                if let reading { Text(reading.sentence).font(metrics.font(.callout)).foregroundStyle(palette.secondaryText).lineLimit(2) }
                if let gaps = reading?.missing, !gaps.isEmpty {
                    Text("Falta: " + gaps.joined(separator: " · ")).font(metrics.font(.caption))
                        .foregroundStyle(MiniBoxTheme.signalAmber).lineLimit(1)
                }
            }
            HStack(spacing: metrics.space(8)) {
                HStack(spacing: metrics.space(5)) {
                    if current.isPinned { Image(systemName: "pin.fill").accessibilityLabel("Fixada") }
                    Text(item.source + " · ") + Text(item.updatedAt, style: .time)
                    if place == .filtered, let reason = reading?.reason { Text("· " + reason) }
                    else if reader.isReading(item) { Text("· lendo…") }
                    else if current.interaction?.response != nil { Text("· " + TickerAILayerEngine.statusLabel(for: current)) }
                }.lineLimit(1).font(metrics.font(.caption)).foregroundStyle(palette.tertiaryText)
                Spacer(minLength: 0)
                if place == .filtered {
                    Button("Trazer de volta") { reader.setRescued(true, item) }.foregroundStyle(.mint).font(metrics.font(.caption))
                } else if !active { quickButtons(item) }
            }
        }
        .padding(metrics.space(11))
        .overlay(alignment: .leading) {
            if needs { Capsule().fill(MiniBoxTheme.signalAmber).frame(width: 3).padding(.vertical, metrics.space(11)) }
        }
        .background(.white.opacity(active ? 0.1 : hovered == item.id ? 0.045 : 0),
                    in: RoundedRectangle(cornerRadius: metrics.corner(11), style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { controller.open(item) }
        .accessibilityElement(children: .contain).accessibilityAction { controller.open(item) }
        .onHover { inside in
            if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
        }
        .contextMenu {
            Button("Arquivar (E)") { controller.archiveItem(item) }
            Button(current.isRead ? "Marcar como não lida" : "Marcar como lida") { store.markRead(id: item.id, isRead: !current.isRead) }
            Button(current.isPinned ? "Desafixar" : "Fixar") { store.togglePin(id: item.id) }
            if reader.isRescued(item) { Button("Filtrar de novo") { reader.setRescued(false, item) } }
            Button("Copiar texto") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.text, forType: .string)
            }
            Divider()
            filterButtons([.source(item.source), .channel(item.channel)])
        }
    }

    private func detail(_ item: TickerItem, draft: TickerDecisionSession.Draft) -> some View {
        let inset = metrics.space(18)
        return VStack(spacing: 0) {
            ScrollView {
                TickerReadingView(item: item, controller: controller, palette: palette, draft: draft)
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(inset).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            if item.hasPendingInteraction && item.streamID == nil {
                TickerDynamicCardView(item: item, style: palette.visualStyle, store: store, section: .response) {
                    controller.didRespond(to: item.id)
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(.horizontal, inset).padding(.vertical, metrics.space(13))
                .frame(maxWidth: .infinity)
                .background(palette.card)
                .overlay(alignment: .top) { Rectangle().fill(palette.divider).frame(height: 0.75) }
                .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            }
        }
    }
}
