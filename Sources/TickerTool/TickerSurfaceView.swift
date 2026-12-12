import AppKit
import MiniBoxCore
import SwiftUI

struct TickerSurfaceView: View {
    @Bindable var controller: TickerHUDController
    let floating: Bool

    var body: some View {
        TickerSurfaceContent(controller: controller, floating: floating)
            .miniBoxPinch(.ticker, store: controller.config.displayScale)
            .miniBoxDisplay(.ticker, store: controller.config.displayScale, editing: controller.state.isUserEditing)
    }
}

struct TickerPresetBar: View {
    let controller: TickerHUDController
    var inHub = false
    var iconsOnly = false

    private var active: TickerSurfacePreset? {
        guard !inHub || controller.isVisible else { return nil }
        switch controller.state.depth {
        case .whisper: return controller.state.width <= 400 ? .pill : .strip
        case .stack: return .inbox
        case .wideSplit: return .split
        }
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(TickerSurfacePreset.allCases) { preset in
                let selected = active == preset
                Button {
                    controller.applySurfacePreset(preset)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: preset.symbol)
                        if !iconsOnly { Text(inHub && preset == .split ? "Split 2-Way" : preset.title) }
                    }
                    .padding(.horizontal, inHub ? 10 : (iconsOnly ? 5 : 7)).frame(height: 24)
                    .background(.primary.opacity(selected ? 0.16 : 0), in: Capsule())
                    .contentShape(Capsule())
                }
                .help(preset.title)
                .accessibilityLabel(preset.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: inHub ? 12 : 11, weight: .medium))
        .fixedSize()
        .padding(3).background(.primary.opacity(0.07), in: Capsule())
    }
}

private struct TickerSurfaceContent: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var controller: TickerHUDController
    let floating: Bool
    @Environment(\.colorScheme) private var scheme
    private var palette: TickerHUDPalette {
        let config = controller.config
        return .init(theme: config.appearanceTheme, opacity: config.opacity,
                     accent: config.accentSwatch.color, colorScheme: scheme)
    }
    private var bus: MiniBoxUnifiedSurfaceBus { controller.bus }
    private let context = MiniBoxAppContextStore.shared
    private let engine = TickerAILayerEngine.shared
    private var state: MiniBoxSurfaceState { controller.state }
    private var store: TickerStore { controller.store }
    private var items: [TickerItem] { controller.frozenItems ?? controller.visibleItems }
    private var selected: TickerItem? { items.first { $0.id == state.selectedItemID } }
    private var lead: TickerItem? { selected ?? items.first(where: \.hasPendingInteraction) ?? items.first }
    @State private var preview = false
    @State private var hovering = false
    @State private var showApp = false
    @State private var hoveredItem: UUID?
    @State private var hoveredGroup: String?
    @State private var showArchive = false
    @State private var restoreFailed = false
    @State private var collapsedGroups: Set<String> = []
    @State private var showViews = false
    @State private var showWaiting = false
    @State private var dropTarget = false
    @State private var viewName = ""
    @State private var dragFilter: MiniBoxSurfaceFilter?
    @State private var host = TickerHostWindowBox()
    @State private var scrub = TickerTimeScrub()
    private var hasHistory: Bool { items.contains { store.seal(for: $0)?.previousSnapshot != nil } }
    private let warning = MiniBoxTheme.actionToken(for: .warning)
    private let hint = "Segure Espaço · ver o que mudou"
    @FocusState private var commandFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let depth = MiniBoxSurfaceState.depth(width: proxy.size.width, height: proxy.size.height)
            let compact = depth == .whisper
            let narrow = proxy.size.width < metrics.space(500) + 95 * (metrics.text - 1)
            VStack(spacing: 0) {
                if compact && scrub.isTimeScrubbing {
                    temporalBanner(compact: true)
                } else {
                    header(compact: compact, narrow: narrow)
                        .onChange(of: metrics, initial: true) { _, value in
                            if floating && compact { controller.fitWhisper(value) }
                        }
                }
                if !compact {
                    if scrub.isTimeScrubbing {
                        temporalBanner(compact: false)
                    } else if hasHistory {
                        Text(hint).font(metrics.font(.micro)).foregroundStyle(palette.secondaryText)
                            .lineLimit(1).padding(.horizontal, 8).padding(.vertical, 3)
                            .background(palette.subtleSurface, in: Capsule()).padding(.bottom, 4)
                    }
                    if let item = controller.incomingDecision {
                        Button("Nova decisão · Abrir") {
                            if controller.commandOpen { controller.closeCommand() }
                            controller.open(item)
                        }
                        .help(item.source)
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(.orange, in: Capsule()).padding(.bottom, 6)
                    }
                    if let offer = context.suggestion, proxy.size.height >= 155 {
                        suggestion(offer).padding(.bottom, metrics.space(5))
                    }
                    Rectangle().fill(palette.divider).frame(height: 0.75)
                    if controller.commandOpen { commandBar }
                    content(split: depth == .wideSplit, width: proxy.size.width)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .center : .top)
            .background(compact ? palette.backdropTint : palette.cardBackdropTint)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: floating ? (compact ? 23 : 17) : 0, style: .continuous))
            .overlay {
                if floating {
                    RoundedRectangle(cornerRadius: compact ? 23 : 17, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [palette.topSpecularHighlight, palette.divider, palette.divider],
                                                      startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.12)),
                                      lineWidth: 0.75).allowsHitTesting(false)
                    handles
                }
            }
            .onChange(of: proxy.size, initial: true) { _, size in
                state.width = size.width
                state.height = size.height
            }
            .onHover { hovering = $0 }
            .task(id: hovering && compact) {
                endPreview()
                guard compact, hovering else { return }
                try? await Task.sleep(for: .milliseconds(360))
                guard !Task.isCancelled, !state.isUserEditing, controller.outside.isEmpty else { return }
                controller.frozenItems = controller.visibleItems
                state.isUserEditing = true
                preview = true
            }
        }
        .background(TickerHostWindowBinder(box: host))
        .onAppear {
            scrub.start(host: host) { hasHistory }
            if controller.focusedDecision != nil { state.isUserEditing = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if (note.object as? NSWindow) === host.window { scrub.reset() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            scrub.reset()
        }
        .onReceive(NotificationCenter.default.publisher(for: MiniBoxUnifiedSurfaceBus.stopObserverVoiceNotification)) { note in
            if note.object == nil || (note.object as? NSWindow) === host.window {
                if !floating && !state.detached {
                    controller.voice.stopListening(commitFinal: false)
                    controller.decisionVoice.stopListening(commitFinal: false)
                }
            }
        }
        .onDisappear {
            scrub.stop()
            endPreview()
            if !floating && !state.detached { controller.endEditing() }
        }
        .environment(\.colorScheme, palette.preferredColorScheme ?? scheme)
        .buttonStyle(.plain)
        .font(metrics.font(12, weight: .medium))
    }

    private func temporalBanner(compact: Bool) -> some View {
        let peak = items.compactMap { store.seal(for: $0)?.worstIntermediateSnapshot() }
            .max { $0.severity < $1.severity }
        return VStack(spacing: 2) {
            HStack(spacing: 6) {
                Text("⏪ Estado anterior · solte Espaço para voltar ao presente")
                    .lineLimit(compact ? 1 : 2).minimumScaleFactor(0.75)
                if let peak {
                    Text("pior em 8h").fixedSize()
                        .padding(.horizontal, 5).background(warning.borderColor, in: Capsule())
                        .help(peak.payloadFingerprint.text)
                }
            }
            if compact, let item = lead, let before = store.seal(for: item)?.previousSnapshot?.payloadFingerprint {
                Text("\(before.status) · \(before.priority.displayName) · \(before.text)").lineLimit(1)
            }
        }
        .font(metrics.font(.caption).weight(.semibold)).foregroundStyle(warning.foregroundColor)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .frame(maxWidth: .infinity).background(warning.backgroundColor)
    }

    private func endPreview() {
        guard preview else { return }
        preview = false
        if !controller.commandOpen && state.selectedItemID == nil { controller.resume() }
    }

    @ViewBuilder private var handles: some View {
        ForEach([TickerResizeHandleKind.leading, .trailing, .top, .bottom, .bottomLeading, .bottomTrailing], id: \.self) { edge in
            let side = edge == .leading || edge == .trailing
            let horizontal = edge == .bottom || edge == .top
            TickerSurfaceResizeHandle(handle: edge, spec: TickerHUDController.spec,
                                      onBegin: controller.beginGesture, onEnd: controller.finishGesture)
                .frame(width: horizontal ? nil : (side ? 6 : 15), height: side ? nil : (horizontal ? 6 : 15))
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: horizontal ? (edge == .top ? .top : .bottom) : (edge == .leading || edge == .bottomLeading ? .bottomLeading : .bottomTrailing))
        }
    }

    private func header(compact: Bool, narrow: Bool) -> some View {
        let hidden = controller.outside.count
        let pending = store.foregroundDecisions.count
        let decisionVoice = controller.focusedDecision.map { _ in controller.decisionVoice }
        let listening = (decisionVoice ?? controller.voice).state.isListening
        return HStack(spacing: compact ? metrics.space(7) : 7) {
            if floating {
                MiniBoxWindowDragGrip()
            }
            if floating || state.paneMode == .split {
                MiniBoxScaleButton(.ticker, store: controller.config.displayScale)
            }
            if floating && !compact {
                ViewThatFits(in: .horizontal) {
                    if !narrow { TickerPresetBar(controller: controller) }
                    TickerPresetBar(controller: controller, iconsOnly: true)
                    Menu {
                        ForEach(TickerSurfacePreset.allCases) { preset in
                            Button(preset.title, systemImage: preset.symbol) { controller.applySurfacePreset(preset) }
                        }
                    } label: { Image(systemName: "rectangle.stack") }
                    .menuStyle(.borderlessButton).fixedSize()
                }
            }
            headerActions(compact: compact, hidden: hidden, pending: pending, listening: listening,
                          decision: decisionVoice != nil, narrow: narrow)
        }
        .padding(.horizontal, compact ? metrics.space(12) : 10)
        .frame(maxWidth: .infinity)
        .frame(height: compact ? metrics.controlHeight(42) : 42)
        .miniBoxWindowDragHandle()
    }

    private func headerActions(compact: Bool, hidden: Int, pending: Int, listening: Bool, decision: Bool, narrow: Bool) -> some View {
        HStack(spacing: narrow ? 7 : metrics.space(9)) {
            Button { showApp.toggle() } label: {
                HStack(spacing: metrics.space(4)) {
                    Image(systemName: context.activeProfile?.symbolName ?? "app.dashed")
                        .foregroundStyle(.mint)
                    if !compact && !narrow && hidden == 0 {
                        ViewThatFits(in: .horizontal) {
                            Text(context.lastExternalAppName.isEmpty ? "MiniBox" : context.lastExternalAppName)
                                .fixedSize()
                            Color.clear.frame(width: 0, height: 0)
                        }
                    }
                }
            }
            .help("Perfil do app ativo")
            .popover(isPresented: $showApp) { appRule }
            if compact && controller.archiveNoticeCount > 0 {
                ViewThatFits(in: .horizontal) {
                    undoPill.fixedSize()
                    Button("Desfazer") { controller.undoArchive() }.foregroundStyle(.mint)
                }
            } else if hidden > 0 {
                Button(narrow ? "+\(hidden)" : "+\(hidden) \(hidden == 1 ? "pendência" : "pendências") fora do filtro", action: controller.revealOutside)
                    .help("Ver pendências fora do filtro")
                    .font(metrics.font(.caption).bold()).foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, metrics.space(8)).padding(.vertical, metrics.space(5)).background(.orange, in: Capsule())
            } else if compact {
                ScrollView(.horizontal, showsIndicators: false) {
                    if let offer = context.suggestion { suggestion(offer) } else { whisper }
                }
            } else {
                if floating {
                    Label("\(pending)", systemImage: "bolt.fill").monospacedDigit()
                        .font(metrics.font(.caption))
                        .foregroundStyle(pending > 0 ? Color.orange : .secondary)
                        .help("Decisões pendentes")
                }
                if let frozen = controller.frozenItems {
                    let ids = Set(frozen.map(\.id))
                    let count = controller.visibleItems.filter { !ids.contains($0.id) && (!$0.isRead || $0.hasPendingInteraction) }.count
                    if count > 0 {
                        Button("+\(count)", action: controller.closeDetail).monospacedDigit().foregroundStyle(.mint)
                            .help("Ver novas mensagens")
                    }
                }
            }
            Spacer(minLength: 0)
            if !compact {
                Button {
                    controller.changeFilters(state.pinnedFilters, mute: !state.muteInformational)
                } label: {
                    Image(systemName: state.muteInformational ? "bell.slash.fill" : "bell")
                }.help("Silenciar informativos")
                if TickerHUDAssistantUndoStore.shared.canUndo {
                    Button(action: controller.undoCommand) { Image(systemName: "arrow.uturn.backward") }.help("Desfazer comando")
                }
            }
            Menu { archiveActions } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Mais opções de arquivamento")
                .popover(isPresented: $showArchive) { archiveDrawer }
            if !compact && (selected != nil || controller.showingOutside) {
                Button(action: controller.closeDetail) { Image(systemName: "chevron.backward.circle") }.help("Voltar à fila")
            }
            if floating && compact {
                Button { controller.applySurfacePreset(.inbox) } label: {
                    Label("Inbox", systemImage: "rectangle.stack")
                        .font(.system(size: 11, weight: .semibold)).fixedSize()
                        .padding(.horizontal, 8).frame(height: 25)
                        .background(.primary.opacity(0.12), in: Capsule())
                }.help("Abrir Inbox")
            }
            if compact && TickerHUDAssistantUndoStore.shared.canUndo {
                Button(action: controller.undoCommand) { Image(systemName: "arrow.uturn.backward") }.help("Desfazer comando")
            }
            Button { controller.openCommand() } label: { Image(systemName: "command") }.help("Comando rápido")
            Button(action: controller.toggleVoice) {
                Image(systemName: listening ? "waveform" : "mic")
                    .foregroundStyle(listening ? Color.orange : .primary)
            }.help(!decision ? "Ditar comando" : "Preparar resposta por voz")
            if floating {
                Button { controller.toggleMaximize() } label: {
                    Image(systemName: controller.isMaximized
                          ? "arrow.down.right.and.arrow.up.left"
                          : "arrow.up.left.and.arrow.down.right")
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .help(controller.isMaximized ? "Restaurar tamanho anterior (⌘⇧F)" : "Maximizar janela (⌘⇧F)")
                if bus.isPrismAvailable && bus.bridge != nil {
                    Button { bus.dock() } label: { Image(systemName: "sidebar.right") }.help("Acoplar no Prism")
                }
                Button { controller.hideHUD() } label: {
                    Image(systemName: "xmark").foregroundStyle(.secondary)
                }.help("Ocultar painel")
            }
        }
        .font(.system(size: metrics.icon(13), weight: .medium))
        .frame(minHeight: compact ? metrics.controlHeight(42) : 32)
    }

    @ViewBuilder private var whisper: some View {
        if let item = lead {
            let headline = engine.cleanLayer1Title(for: item)
            Button { controller.open(item) } label: {
                HStack(spacing: metrics.space(5)) {
                    Text("◉").foregroundStyle(item.hasPendingInteraction ? Color.orange : .mint)
                    Text(preview ? engine.cleanLayer1Takeaway(for: item) :
                         "\(item.source)\(item.hasPendingInteraction ? " precisa de você" : "") · \(headline)").font(metrics.font(.callout)).lineLimit(1)
                    if items.count > 1 { Text("+\(items.count - 1)").foregroundStyle(.secondary) }
                }
            }.help(hasHistory ? hint : headline)
            if hasHistory {
                Text(hint).font(metrics.font(.micro)).foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 6).background(palette.subtleSurface, in: Capsule())
            }
            if preview {
                if let interaction = item.interaction, item.hasPendingInteraction, item.streamID == nil {
                    ForEach(interaction.actions.prefix(2)) { action in
                        Button(action.label) {
                            // Whisper never submits a hidden form or an unreviewed draft.
                            let draft = store.decisions.draft(for: item)
                            if action.requiresInput || !interaction.blocks.isEmpty || interaction.input != nil ||
                                draft.hasUnconfirmedObserverDraft || !draft.inputText.isEmpty {
                                controller.open(item)
                                return
                            }
                            if case .committed = store.decisions.commit(draft, actionID: action.id, explicitClick: true, store: store) {
                                controller.closeDetail()
                            } else { controller.open(item) }
                        }.foregroundStyle(.mint).lineLimit(1)
                    }
                } else {
                    Button("Abrir") { controller.open(item) }.foregroundStyle(.mint)
                }
                Button("Fila") { controller.expandTemporarily() }.foregroundStyle(.secondary)
            }
        } else {
            Button("Fila em dia") { controller.expandTemporarily() }.foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var archiveActions: some View {
        let count = store.activeItems.filter { !$0.hasPendingInteraction }.count
        Button("Arquivar concluídas (\(count))", systemImage: "archivebox") { controller.archiveCompleted() }
            .disabled(count == 0)
        Button("Arquivadas (\(store.archivedItems.count))", systemImage: "tray.full") {
            restoreFailed = false
            showArchive = true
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
                HStack(spacing: 5) {
                    Text(count == 1 ? "Arquivado ·" : "\(count) itens arquivados ·")
                    Text("Desfazer").bold().foregroundStyle(.mint)
                    Text("⌘Z").foregroundStyle(.secondary)
                }
                .font(.system(size: 11, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 10).frame(height: 28)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.12)))
            }.help("Desfazer arquivamento (⌘Z)").padding(.vertical, 4)
        }
    }

    private var waitingDrawer: some View {
        MiniBoxPopoverShell(size: .compact) {
            MiniBoxPopoverHeader(icon: "clock", accent: .mint, title: "Em espera",
                                 subtitle: "Retorno por condição", badge: "\(store.waitingItems.count)")
            ForEach(store.waitingItems) { item in
                MiniBoxPopoverCard {
                    VStack(alignment: .leading, spacing: metrics.space(8)) {
                        Text("\(item.source) · \(item.text)").font(metrics.font(.headline)).lineLimit(2)
                        if let matcher = store.returns.condition(for: item)?.matcher {
                            Text("\(matcher.sourceContains) · \(matcher.kind.rawValue)").foregroundStyle(.secondary)
                        }
                        MiniBoxPopoverFooter {
                            Button("Trazer de volta") {
                                store.returns.cancel(item.id)
                                showWaiting = false
                                controller.open(item)
                            }.foregroundStyle(.mint)
                            Spacer(minLength: 0)
                            Button("Cancelar espera") { store.returns.cancel(item.id) }
                        }.buttonStyle(.plain)
                    }.padding(metrics.space(12))
                }
            }
        }
    }

    private func quickFilter(_ title: String, _ filters: [MiniBoxSurfaceFilter], color: Color = .mint) -> some View {
        let active = !controller.showingOutside && state.pinnedFilters == filters
        return Button {
            controller.changeFilters(active ? [] : filters)
        } label: {
            Text(title).lineLimit(1).padding(.horizontal, 7).frame(height: 22)
                .foregroundStyle(active ? Color.black : color)
                .background(color.opacity(active ? 0.94 : 0.13), in: Capsule())
                .contentShape(Capsule())
        }.accessibilityAddTraits(active ? .isSelected : [])
    }

    private var filterStrip: some View {
        let config = controller.config
        let queue = store.visibleItems(mutedChannels: config.mutedChannels, focusFilter: config.focusFilter,
                                       appContextFocusChannels: config.appContextFocusChannels).filter {
            !state.muteInformational || $0.hasPendingInteraction || $0.priority != .normal || $0.isPinned
        }
        let pending = queue.filter(\.hasPendingInteraction).count
        let urgent = [MiniBoxSurfaceFilter.priority("urgent"), .priority("breaking")]
        func top(_ values: [String]) -> [String] {
            let counts = Dictionary(grouping: values, by: { $0 }).mapValues(\.count)
            return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(3).map(\.key)
        }
        let agents = top(queue.map(\.source)).map(MiniBoxSurfaceFilter.source)
        let channels = top(queue.map(\.channel)).map(MiniBoxSurfaceFilter.channel)
        let pinned = state.pinnedFilters
        let extras = Array(agents.prefix(2)) + channels + Array(agents.dropFirst(2))
        let custom = pinned.count == 1 && pinned.contains(where: { extras.contains($0) }) ? [] : pinned
        return HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    quickFilter("Tudo (\(queue.count))", [])
                    quickFilter("⚡ Decisões (\(pending))", [.pending], color: pending > 0 ? .orange : .secondary)
                    if queue.contains(where: { $0.priority != .normal }) || pinned == urgent {
                        quickFilter("🔴 Urgentes", urgent, color: .red)
                    }
                    if custom != [.pending] && custom != urgent {
                        ForEach(custom, id: \.self) { filter in
                            Button { remove(filter) } label: {
                                HStack(spacing: 4) { Text(filter.label); Image(systemName: "xmark") }
                                    .padding(.horizontal, 7).frame(height: 22)
                                    .background(.mint.opacity(0.26), in: Capsule()).foregroundStyle(.mint)
                            }
                            .simultaneousGesture(DragGesture(minimumDistance: 5).onEnded { drag in
                                if abs(drag.translation.height) > 20 { remove(filter) }
                            })
                        }
                    }
                    if !store.waitingItems.isEmpty {
                        Button("Em espera (\(store.waitingItems.count))") { showWaiting.toggle() }
                            .popover(isPresented: $showWaiting) { waitingDrawer }
                    }
                    ForEach(extras, id: \.self) { filter in
                        quickFilter(filter.label, [filter], color: pinned == [filter] ? .mint : palette.primaryText)
                    }
                }.fixedSize().frame(height: 28)
            }
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { payload, _ in
                guard let filter = dragFilter, payload.first == filter.label else { return false }
                controller.pin(filter)
                dragFilter = nil
                return true
            }
            Button { showViews.toggle() } label: { Image(systemName: "bookmark").frame(width: 18, height: 24) }
                .popover(isPresented: $showViews) { presets }.help("Filtros salvos")
            Button { restoreFailed = false; showArchive = true } label: {
                Image(systemName: "archivebox").frame(width: 18, height: 24)
            }.help("Arquivadas (\(store.archivedItems.count))").accessibilityLabel("Arquivadas")
        }
        .font(.system(size: min(12, 11 * metrics.text), weight: .semibold))
        .padding(.horizontal, 8).frame(height: 28)
    }

    private func remove(_ filter: MiniBoxSurfaceFilter) {
        controller.changeFilters(state.pinnedFilters.filter { $0 != filter })
    }

    private var presets: some View {
        MiniBoxPopoverShell(size: .compact) {
            MiniBoxPopoverHeader(icon: "line.3.horizontal.decrease.circle", accent: .mint, title: "Filtros salvos",
                                 subtitle: "Salve ou aplique uma seleção.", badge: "\(state.savedFilterViews.count)")
            HStack {
                TextField("Nome da seleção", text: $viewName)
                Button("Salvar") {
                    state.savedFilterViews.append(.init(name: viewName, filters: state.pinnedFilters))
                    viewName = ""
                    showViews = false
                }.disabled(viewName.trimmingCharacters(in: .whitespaces).isEmpty || state.pinnedFilters.isEmpty)
            }
            if !state.savedFilterViews.isEmpty {
                Divider()
                ForEach(state.savedFilterViews) { view in
                    HStack {
                        Button(view.name) { controller.changeFilters(view.filters); showViews = false }
                        Spacer()
                        Button {
                            if view.fromDeck { controller.deckStore.removeWidget(id: view.id) }
                            else { state.savedFilterViews.removeAll { $0.id == view.id } }
                        } label: { Image(systemName: "trash") }
                    }
                }
            }
        }
    }

    private var appRule: some View {
        MiniBoxPopoverShell(size: .compact) {
            MiniBoxPopoverHeader(icon: "macwindow", accent: .mint,
                                 title: context.lastExternalAppName.isEmpty ? "MiniBox" : context.lastExternalAppName,
                                 subtitle: "Configuração do Ticker neste app")
            if let rule = context.activeProfile?.surfaceRule {
                if let frame = rule.frame { Text("\(Int(frame.width)) × \(Int(frame.height)) · \(Int(frame.minX)), \(Int(frame.minY))") }
                if let filters = rule.filters {
                    Text(filters.isEmpty ? "Sem filtros" : filters.map(\.label).joined(separator: " · "))
                }
                if let mute = rule.mute {
                    Text(mute ? "Informativos silenciados" : "Informativos ativos").foregroundStyle(.secondary)
                }
                if let text = rule.readingScale { Text("Texto · \(Int((text * 100).rounded()))%") }
                if let density = rule.density { Text("Espaçamento · \(density.label)") }
                Button("Limpar regra") { context.clearSurfaceRule(); showApp = false }
            } else { Text("Sem regra salva").foregroundStyle(.secondary) }
            Button("Usar configuração atual") {
                context.suggestSurface(before: context.activeProfile?.surfaceRule ?? .init(),
                                       after: controller.rule)
                context.acceptSurface()
                showApp = false
            }.disabled(context.lastExternalBundleID.isEmpty)
        }
    }

    private func suggestion(_ offer: MiniBoxAppContextStore.SurfaceSuggestion) -> some View {
        HStack(spacing: metrics.space(9)) {
            Text(offer.savedID == nil ? "Manter assim no \(offer.name)?" : "Salvo para \(offer.name)").lineLimit(1)
            if offer.savedID == nil { Button("Sim") { context.acceptSurface() }.foregroundStyle(.mint) }
            Button("Desfazer") {
                controller.undoExample()
            }.foregroundStyle(.secondary)
        }
        .font(metrics.font(.caption))
        .padding(.horizontal, metrics.space(14)).frame(minHeight: metrics.controlHeight(34)).background(.regularMaterial, in: Capsule())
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
        }.padding(metrics.space(12)).background(.white.opacity(0.05))
    }

    @ViewBuilder private func content(split: Bool, width: CGFloat) -> some View {
        let available = max(0, width - 10)
        let queueMin = min(available * 0.34, max(metrics.space(196), 180 * metrics.text))
        let detailMin = min(available * 0.65, max(metrics.space(344), 340 * metrics.text))
        let queueWidth = state.paneWidth(.queue, available: available, minimum: queueMin, otherMinimum: detailMin)
        HStack(spacing: 0) {
            if split || selected == nil {
                VStack(spacing: 0) {
                    filterStrip
                    feed.safeAreaInset(edge: .bottom, spacing: 0) { undoPill }
                }
                .frame(width: split ? queueWidth : nil)
                .background(split ? palette.subtleSurface.opacity(0.48) : .clear)
            }
            if split {
                MiniBoxSplitDivider(state: state, split: .queue, available: available, minimum: queueMin, otherMinimum: detailMin)
            }
            if let item = selected {
                let draft = store.decisions.draft(for: item)
                if scrub.isTimeScrubbing, let seal = store.seal(for: item), seal.previousSnapshot != nil {
                    ScrollView {
                        TickerTemporalCard(item: item, seal: seal, expanded: true)
                            .padding(metrics.space(16)).textSelection(.enabled)
                    }.frame(maxWidth: .infinity)
                } else if draft.isSuperseded && item.hasPendingInteraction {
                    VStack {
                        Button("Card atualizado · Recarregar") { controller.open(item) }
                            .buttonStyle(.borderedProminent).padding(.top, metrics.space(10))
                        detail(item, draft: draft, width: split ? available - queueWidth : width, split: split).disabled(true)
                    }
                } else {
                    detail(item, draft: draft, width: split ? available - queueWidth : width, split: split).id(item.id)
                }
            } else if split {
                ContentUnavailableView("Selecione uma mensagem", systemImage: "text.alignleft")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private var feed: some View {
        let queue = items
        let groups = engine.buildSemanticClusters(for: queue)
        let byID = Dictionary(queue.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ScrollViewReader { proxy in
            ScrollView {
                queueRows(groups, byID: byID)
            }
            .onChange(of: state.selectedItemID) { _, id in
                guard let id, let group = groups.first(where: { $0.itemIDs.contains(id) }) else { return }
                collapsedGroups.remove(group.id)
                proxy.scrollTo(id)
            }
        }
    }

    private func queueRows(_ groups: [TickerSemanticCluster], byID: [UUID: TickerItem]) -> some View {
        LazyVStack(alignment: .leading, spacing: metrics.space(3)) {
            if byID.isEmpty { ContentUnavailableView("Fila em dia", systemImage: "tray") }
            ForEach(groups) { group in
                let collapsed = collapsedGroups.contains(group.id)
                if group.itemIDs.count > 1 {
                    HStack(spacing: 2) {
                        Button {
                            if collapsed { collapsedGroups.remove(group.id) } else { collapsedGroups.insert(group.id) }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                                    .font(.system(size: metrics.icon(9), weight: .bold))
                                Text(group.title).lineLimit(1)
                                Spacer(minLength: 0)
                                if group.hasCriticalAlert {
                                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                                        .accessibilityLabel("Crítico")
                                }
                                Text("\(group.itemIDs.count)").monospacedDigit()
                            }
                            .font(metrics.font(.caption).weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(6))
                            .contentShape(Rectangle())
                        }.help(collapsed ? "Expandir \(group.title)" : "Recolher \(group.title)")
                        if !group.hasPendingAction {
                            archiveButton("Arquivar grupo", highlighted: hoveredGroup == group.id) {
                                controller.archiveCompleted(group: group.itemIDs)
                            }
                        }
                    }
                    .onHover { inside in
                        if inside { hoveredGroup = group.id } else if hoveredGroup == group.id { hoveredGroup = nil }
                    }
                }
                if !collapsed || group.itemIDs.count == 1 {
                    ForEach(group.itemIDs, id: \.self) { id in
                        if let item = byID[id] {
                            if scrub.isTimeScrubbing, let seal = store.seal(for: item), seal.previousSnapshot != nil {
                                TickerTemporalCard(item: item, seal: seal, expanded: false)
                                    .padding(metrics.space(11)).id(id)
                            } else {
                                row(item).id(id)
                            }
                        }
                    }
                }
            }
        }.padding(metrics.space(9))
    }

    private func archiveButton(_ title: String, highlighted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "archivebox")
                .font(metrics.font(.callout).weight(.medium))
                .frame(width: 25, height: 24)
                .background(.primary.opacity(highlighted ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title).help(title)
        .opacity(highlighted ? 1 : 0.44)
    }

    private func row(_ item: TickerItem) -> some View {
        let pending = item.hasPendingInteraction && item.streamID == nil
        let urgent = item.priority != .normal
        let accent = urgent ? MiniBoxTheme.vermilion : (pending ? MiniBoxTheme.signalAmber : palette.secondaryText)
        let active = state.selectedItemID == item.id
        let current = store.items.first(where: { $0.id == item.id }) ?? item
        let status = TickerAILayerEngine.statusLabel(for: item)
        return VStack(alignment: .leading, spacing: metrics.space(5)) {
            HStack(alignment: .top, spacing: 4) {
                Button { controller.open(item) } label: {
                    Text(engine.cleanLayer1Title(for: item))
                        .font(metrics.font(max(13, controller.config.fontSize), weight: active || pending ? .semibold : .medium,
                                           design: controller.config.fontStyle.fontDesign))
                        .foregroundStyle(palette.primaryText.opacity(active || pending ? 1 : 0.84))
                        .lineLimit(2).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.help(item.text)
                archiveButton("Arquivar (E)", highlighted: hoveredItem == item.id) {
                    controller.archiveItem(item)
                }
                .opacity(pending && !current.isRead && hoveredItem != item.id ? 0 : 1)
            }
            HStack(spacing: metrics.space(5)) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: metrics.space(5)) {
                        badge(.source(item.source))
                        badge(.channel(item.channel))
                    }
                    badge(.source(item.source))
                }
                Text("·")
                Text(item.updatedAt, style: .time).monospacedDigit()
                if current.isPinned { Image(systemName: "pin.fill").accessibilityLabel("Fixada") }
                Spacer(minLength: 0)
                if pending {
                    Button("Responder") { controller.open(item) }
                        .font(metrics.font(.micro).weight(.semibold))
                        .foregroundStyle(accent).padding(.horizontal, metrics.space(7)).padding(.vertical, metrics.space(3))
                        .background(accent.opacity(0.12), in: Capsule()).layoutPriority(1)
                } else if item.interaction != nil || item.incidentStatus != nil {
                    badge(.status(status)).foregroundStyle(accent)
                }
            }
            .font(metrics.font(.caption)).foregroundStyle(palette.secondaryText.opacity(0.83)).lineLimit(1)
            if let source = store.returns.condition(for: item)?.triggerSource {
                Label("Agora dá para decidir · \(source) respondeu", systemImage: "checkmark.circle")
                    .font(metrics.font(.caption).bold()).foregroundStyle(.mint)
            }
        }
        .padding(.leading, metrics.space(13))
        .overlay(alignment: .leading) {
            if pending || urgent {
                Capsule().fill(accent).frame(width: 3)
            } else {
                Circle().fill(accent.opacity(current.isRead ? 0.26 : 0.66)).frame(width: 5, height: 5)
            }
        }
        .padding(metrics.space(11))
        .background(Color.primary.opacity(active ? 0.105 : hoveredItem == item.id ? 0.045 : 0),
                    in: RoundedRectangle(cornerRadius: metrics.corner(11), style: .continuous))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hoveredItem = item.id } else if hoveredItem == item.id { hoveredItem = nil }
        }
        .contextMenu {
            Button("Arquivar (E)", systemImage: "archivebox") { controller.archiveItem(item) }
            Button(current.isRead ? "Marcar como não lida" : "Marcar como lida",
                   systemImage: current.isRead ? "envelope" : "envelope.open") {
                store.markRead(id: item.id, isRead: !current.isRead)
            }
            Button(current.isPinned ? "Desafixar" : "Fixar", systemImage: current.isPinned ? "pin.slash" : "pin") {
                store.togglePin(id: item.id)
            }
            Button("Copiar texto", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.text, forType: .string)
            }
            Divider()
            ForEach([MiniBoxSurfaceFilter.source(item.source), .channel(item.channel), .status(status)], id: \.self) { filter in
                Button("Fixar \(filter.label)", systemImage: "pin") { controller.pin(filter) }
            }
        }
        .draggable("minibox.ticker.card.\(item.id.uuidString)")
    }

    private func badge(_ filter: MiniBoxSurfaceFilter) -> some View {
        Button(filter.label) { controller.pin(filter) }
            .onDrag {
                dragFilter = filter
                return NSItemProvider(object: filter.label as NSString)
            }.help("Fixar \(filter.label)")
    }

    private func detail(_ item: TickerItem, draft: TickerDecisionSession.Draft, width: CGFloat, split: Bool) -> some View {
        let connected = TickerConnectedContext(references: draft.references, store: store)
        let decision = item.hasPendingInteraction && item.streamID == nil
        let prompt = VStack(alignment: .leading, spacing: metrics.space(8)) {
            TickerDetailHeader(item: item, store: store, draft: draft, context: decision ? connected : nil) {
                controller.archiveItem(item)
            }
            let title = engine.cleanLayer1Title(for: item)
            if decision && title != item.text {
                DisclosureGroup {
                    Text(verbatim: item.text).textSelection(.enabled).font(metrics.font(.body))
                } label: {
                    Text(title).font(metrics.font(20, weight: .bold)).lineLimit(2)
                }
            } else {
                Text(title)
                    .font(metrics.font(max(20, controller.config.fontSize + 6), weight: .bold, design: controller.config.fontStyle.fontDesign))
                    .foregroundStyle(palette.primaryText.opacity(0.96))
                    .lineSpacing(metrics.space(2))
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        let inset = metrics.space(18)
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: metrics.space(14)) {
                    prompt
                    if !controller.detailChanges.isEmpty { changes(item) }
                    if decision {
                        if let condition = store.returns.condition(for: item), let source = condition.triggerSource {
                            VStack(alignment: .leading, spacing: metrics.space(5)) {
                                Label("Agora dá para decidir · \(source) respondeu", systemImage: "checkmark.circle.fill")
                                    .font(metrics.font(.callout).bold()).foregroundStyle(.mint)
                                if let trigger = connected.sources.first(where: { $0.id.itemID == condition.trigger?.itemID }) {
                                    Text(trigger.evidence)
                                        .lineLimit(3).textSelection(.enabled)
                                }
                            }.padding(metrics.space(10)).frame(maxWidth: .infinity, alignment: .leading)
                                .background(.mint.opacity(0.09), in: RoundedRectangle(cornerRadius: metrics.corner(10)))
                        }
                    }
                    TickerGenerativeDetailView(item: item, style: palette.visualStyle, accent: .mint,
                                               onHeightChanged: nil, store: store,
                                               onActionCommitted: { _, _ in controller.didRespond(to: item.id) },
                                               sideBySide: width >= 740 * max(1, metrics.text), draft: draft,
                                               context: decision ? connected.text : MiniBoxContextVault.shared.injection.text,
                                               onDeferred: { controller.closeCommand(); controller.closeDetail() })
                }
                .padding(inset).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) { if !split { undoPill } }
            if decision {
                replyDock(item)
                    .padding(.horizontal, inset).padding(.vertical, metrics.space(13))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.subtleSurface)
                    .background(palette.cardBackdropTint.opacity(0.82))
                    .background(.ultraThinMaterial)
                    .overlay(alignment: .top) { Rectangle().fill(palette.divider).frame(height: 0.75) }
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(12)).strokeBorder(.mint.opacity(dropTarget && decision ? 0.8 : 0), lineWidth: 2).allowsHitTesting(false))
        .dropDestination(for: String.self) { values, _ in
            guard !draft.isSuperseded, decision, let payload = values.first, payload.hasPrefix("minibox.ticker.card."),
                  let id = UUID(uuidString: String(payload.dropFirst("minibox.ticker.card.".count))),
                  id != item.id, let card = store.activeItems.first(where: { $0.id == id }) else { return false }
            draft.attach(TickerContextSource(card: card).id)
            return true
        } isTargeted: { dropTarget = $0 }
    }

    private func replyDock(_ item: TickerItem) -> some View {
        var card = TickerDynamicCardView(item: item, style: palette.visualStyle, store: store,
                                         onActionCommitted: { _, _ in controller.didRespond(to: item.id) })
        card.embedded = true
        card.section = .response
        card.onDeferred = { controller.closeCommand(); controller.closeDetail() }
        return card
    }

    private func changes(_ item: TickerItem) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(9)) {
            Label("O que mudou desde a última leitura", systemImage: "clock.arrow.circlepath").font(metrics.font(.headline))
            ForEach(controller.detailChanges, id: \.label) { change in
                Text(change.label).font(metrics.font(.caption).bold()).foregroundStyle(.secondary)
                Text("Antes  \(change.before)").foregroundStyle(.secondary)
                Text("Agora  \(change.after)").foregroundStyle(.mint)
            }
            DisclosureGroup("Ver original completo") {
                Text([item.text, item.details, item.fullContent].compactMap { $0 }.joined(separator: "\n\n"))
                    .font(metrics.font(.body).monospaced()).textSelection(.enabled)
            }
        }.padding(metrics.space(12)).background(.mint.opacity(0.08), in: RoundedRectangle(cornerRadius: metrics.corner(12)))
    }
}

// Historical evidence is read-only. Never put an old payload into a live decision or its AI cache.
private struct TickerTemporalCard: View {
    typealias Field = TickerReadDiffEngine.Field
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let seal: TickerReadDiffEngine.Seal
    let expanded: Bool
    private let warning = MiniBoxTheme.actionToken(for: .warning)

    var body: some View {
        if let old = seal.previousSnapshot?.payloadFingerprint {
            let current = seal.currentSnapshot.payloadFingerprint
            let changed = current.changes(from: old)
            VStack(alignment: .leading, spacing: metrics.space(6)) {
                Text(item.source).font(metrics.font(.caption)).foregroundStyle(.secondary)
                field(.text, "Título", old.text, current.text, changed)
                field(.status, "Estado", old.status, current.status, changed)
                field(.priority, "Prioridade", old.priority.displayName, current.priority.displayName, changed)
                field(.details, "Detalhes", old.details, current.details, changed)
                if expanded || changed.contains(.fullContent) {
                    field(.fullContent, "Conteúdo", old.fullContent, current.fullContent, changed)
                }
                field(.metrics, "Métricas", summary(old.metrics), summary(current.metrics), changed)
                if let peak = seal.worstIntermediateSnapshot()?.payloadFingerprint {
                    Text("pior em 8h · \(peak.priority.displayName) \(peak.status) · \(peak.text)")
                        .font(metrics.font(.caption).bold()).foregroundStyle(warning.foregroundColor)
                        .padding(5).background(warning.backgroundColor, in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(changed.isEmpty ? 0.55 : 1)
        }
    }

    private func summary(_ cards: [TickerMetricCard]) -> String {
        cards.map { card in
            [card.label, card.value, card.delta, card.tone == .normal ? nil : card.tone.rawValue]
                .compactMap { $0 }.joined(separator: " ")
        }.joined(separator: " · ")
    }

    @ViewBuilder private func field(_ field: Field, _ label: String, _ before: String?, _ after: String?, _ changed: Set<Field>) -> some View {
        if changed.contains(field) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(label) · antes → agora").font(metrics.font(.micro).bold())
                Text(verbatim: before.flatMap { $0.isEmpty ? nil : $0 } ?? "—").lineLimit(expanded ? nil : 2)
                Text(verbatim: "→ " + (after.flatMap { $0.isEmpty ? nil : $0 } ?? "—")).lineLimit(expanded ? nil : 2)
            }
            .foregroundStyle(warning.foregroundColor).padding(6)
            .background(warning.backgroundColor, in: RoundedRectangle(cornerRadius: 7))
        } else if let before, !before.isEmpty {
            Text(verbatim: before).lineLimit(expanded ? nil : 2)
                .font(metrics.font(field == .text ? .headline : .callout))
        }
    }
}
