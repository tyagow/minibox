import MiniBoxSharedCore
import SwiftUI

// Adaptive shell (plan §1 Z0/Z1, §6 iPad):
// - iPhone (compact width): Radar list, focus and card review.
// - iPad (regular width): NavigationSplitView queue + detail, and a 1-tap Teatro that hides the queue
//   and gives ~65% to the canvas and ~35% to the verbatim proof rail with a welded decision footer.
// No auto-advance during review. The current selection is preserved while new data arrives.

struct MobileRadarRootView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(MobileRadarStore.self) private var store
    @State private var brief = MobileAudioBriefPlayer()

    var body: some View {
        Group {
            if sizeClass == .regular {
                MobilePadRadarView(brief: brief)
            } else {
                MobilePhoneRadarView(brief: brief)
            }
        }
        .safeAreaInset(edge: .top) { MobileBanner() }
        .onChange(of: store.selectedID) { _, _ in brief.stop() }
    }
}

// MARK: - Shared presentation state

/// Sheets that both shells can open.
private struct MobileSheets: ViewModifier {
    @Binding var proof: MobileProofFocus?
    @Binding var chatCard: MobileRadarCard?
    @Binding var decisionCard: MobileRadarCard?
    @Binding var showQueue: Bool
    @Binding var showSettings: Bool
    var choice: MobileRadarAction? = nil
    @Environment(MobileRadarStore.self) private var store

    func body(content: Content) -> some View {
        content
            .sheet(item: $proof) { focus in
                if let card = store.board.active.first(where: { $0.id == focus.cardID }) {
                    MobileProofSheet(card: card, spans: focus.spans, reading: focus.reading)
                }
            }
            .sheet(item: $chatCard) { card in MobileQuickChatSheet(card: card) }
            .sheet(item: $decisionCard) { card in MobileDecisionSheetContainer(card: card, choice: choice) }
            .sheet(isPresented: $showQueue) { MobileQueueSheet() }
            .sheet(isPresented: $showSettings) { MobileSettingsSheet() }
    }
}

// MARK: - iPhone

struct MobilePhoneRadarView: View {
    let brief: MobileAudioBriefPlayer
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var geometry
    @AppStorage("veto.radar.decisions") private var decisions = true
    @AppStorage("veto.radar.news") private var news = true
    @AppStorage("veto.radar.filtered") private var filtered = false

    @State private var opened: UUID?
    @State private var focus = false
    @State private var proof: MobileProofFocus?
    @State private var chatCard: MobileRadarCard?
    @State private var decisionCard: MobileRadarCard?
    @State private var choice: MobileRadarAction?
    @State private var showQueue = false
    @State private var showSettings = false
    @FocusState private var searchFocused: Bool
    @State private var searching = false
    @State private var query = ""

    private var animation: Animation {
        reduceMotion ? .linear(duration: 0) : .spring(duration: 0.38, bounce: 0.12)
    }

    var body: some View {
        let cards = store.visibleCards
        ZStack {
            if let card = cards.first(where: { $0.id == opened }) {
                VStack(spacing: 5) {
                    navigation(card)
                    detail(card)
                        .matchedGeometryEffect(id: card.id, in: geometry, properties: reduceMotion ? [] : .frame)
                }
                .padding(.horizontal, 12)
                .transition(.opacity)
            } else {
                VStack(spacing: 6) {
                    heading.padding(.horizontal, 18)
                    if focus {
                        if let card = store.selectedCard {
                            focusControls(card, cards).padding(.horizontal, 18)
                            detail(card).id(card.id).padding(.horizontal, 12)
                        } else {
                            MobileConnectionNotice().padding(.horizontal, 18)
                            MobileEmptyRadar()
                        }
                    } else {
                        list(cards)
                        if let selected = store.selectedCard {
                            MobileComposer(card: selected, brief: brief, compact: true, searching: searching)
                                .padding(.horizontal, 16)
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .tint(.white)
        .padding(.bottom, 5)
        .background(MobileDusk())
        .buttonStyle(.plain)
        .modifier(MobileSheets(proof: $proof, chatCard: $chatCard, decisionCard: $decisionCard,
                               showQueue: $showQueue, showSettings: $showSettings, choice: choice))
        .onChange(of: store.selectedID) { _, id in
            store.prefetchAround(id)
            if showQueue && !focus { opened = id }
        }
        .sensoryFeedback(.selection, trigger: focus)
        .sensoryFeedback(.selection, trigger: decisionCard?.id) { _, id in id != nil }
        .onChange(of: cards.map(\.id)) { _, ids in
            if let opened, !ids.contains(opened) { self.opened = nil }
        }
        #if DEBUG
        .onAppear {
            guard store.fixtureMode else { return }
            switch MobileRadarFixtures.screen {
            case "focus": focus = true
            case "card", "long", "fourActions", "thread": opened = cards.first?.id
            case "reply": decisionCard = cards.first { $0.actions.contains(where: \.requiresInput) }
            case "chat": chatCard = cards.first
            case "markdown":
                if let first = cards.first {
                    opened = first.id
                    proof = MobileProofFocus(cardID: first.id, spans: [], reading: true)
                }
            default: break
            }
        }
        #endif
    }

    private func list(_ cards: [MobileRadarCard]) -> some View {
        let matches = cards.filter { query.isEmpty || [$0.title, $0.source, $0.summary ?? ""].joined(separator: " ").localizedCaseInsensitiveContains(query) }
        let pending = matches.filter(\.isPendingDecision)
        let articles = matches.filter { !$0.isPendingDecision && !$0.isFiltered }
        let cut = matches.filter(\.isFiltered)
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                MobileConnectionNotice()
                if searching {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        TextField("Buscar no Radar", text: $query,
                                  prompt: Text("Buscar no Radar").foregroundColor(Dusk.secondary))
                            .accessibilityLabel("Buscar no Radar")
                            .focused($searchFocused)
                            .onAppear { searchFocused = true }
                    }
                    .padding(.horizontal, 12).frame(minHeight: 44).duskGlass()
                }
                if cards.isEmpty {
                    MobileEmptyRadar()
                } else if matches.isEmpty {
                    Text("Nenhum resultado. Tente outro nome ou assunto.")
                        .foregroundStyle(Dusk.muted).padding(.vertical, 12)
                } else {
                    if !pending.isEmpty {
                        section("Precisa de você", expanded: $decisions) {
                            ForEach(pending) { card in
                                MobileDecisionRow(card: card, open: { open(card) }, review: { review(card, $0) })
                                    .matchedGeometryEffect(id: card.id, in: geometry, properties: reduceMotion ? [] : .frame)
                            }
                        }
                    }
                    if !articles.isEmpty {
                        section("Vale saber", expanded: $news) { updates(articles) }
                    }
                    if !cut.isEmpty {
                        section("Filtradas", expanded: $filtered, count: cut.count) { updates(cut) }
                        if !filtered && query.isEmpty { DuskLine() }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 2)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.always)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { if store.connection == .live { store.requestRefresh() } else { store.activate() } }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu {
                    Button("Fila e arquivados", systemImage: "tray.full") { showQueue = true }
                    Button("Ajustes", systemImage: "gearshape") { showSettings = true }
                } label: {
                    HStack(spacing: 10) {
                        Text("V").font(.title3.weight(.medium)).frame(width: 30, height: 30).duskGlass(radius: 10)
                        Text("Veto").font(.headline)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .fixedSize()
                .accessibilityLabel("Veto, fila e ajustes")
                Spacer()
                MobileFreshnessPill()
                Button {
                    withAnimation(animation) { focus = false; searching.toggle(); query = "" }
                } label: {
                    circleIcon(searching ? "xmark" : "magnifyingglass")
                }.accessibilityLabel(searching ? "Fechar busca" : "Buscar")
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            let count = store.pendingDecisionCount()
            HStack(spacing: 4) {
                HStack(spacing: 7) {
                    Text("Radar").font(.title.bold()).lineLimit(1).minimumScaleFactor(0.65)
                    if count > 0 { badge(count) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(count == 1 ? "Radar, uma decisão pendente" : "Radar, \(count) decisões pendentes")
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                modePicker
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
    }

    private var modePicker: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { value in
                Button {
                    withAnimation(animation) { focus = value; searching = false; query = "" }
                } label: {
                    Text(value ? "Foco" : "Lista")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(focus == value ? Dusk.navy : .white)
                        .padding(.horizontal, 12)
                        .frame(minWidth: 68, minHeight: 38)
                        .background {
                            if focus == value {
                                Capsule().fill(Dusk.pearl)
                                    .matchedGeometryEffect(id: "mode", in: geometry, properties: reduceMotion ? [] : .frame)
                            }
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityAddTraits(focus == value ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3).duskGlass(radius: 24, tint: .white.opacity(0.07))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func badge(_ count: Int) -> some View {
        Text("\(count)").font(.footnote.bold()).foregroundStyle(Dusk.navy)
            .padding(.horizontal, 6).frame(minWidth: 21, minHeight: 21)
            .background(Dusk.amber, in: Capsule())
    }

    private func section<Content: View>(_ title: String, expanded: Binding<Bool>, count: Int? = nil,
                                       @ViewBuilder content: () -> Content) -> some View {
        let shown = expanded.wrappedValue || !query.isEmpty
        return VStack(alignment: .leading, spacing: 5) {
            if !query.isEmpty {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            } else {
                Button {
                    withAnimation(animation) { expanded.wrappedValue.toggle() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold))
                            .rotationEffect(.degrees(shown ? 90 : 0)).frame(width: 14)
                        Text(title).font(.headline)
                        if let count { badge(count) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .contentShape(Rectangle())
                }
                .accessibilityValue(shown ? "Expandida" : "Recolhida")
            }
            if shown {
                content().transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func updates(_ cards: [MobileRadarCard]) -> some View {
        VStack(spacing: 0) {
            DuskLine()
            ForEach(cards) { card in
                MobileNewsRow(card: card) { open(card) }
                    .matchedGeometryEffect(id: card.id, in: geometry, properties: reduceMotion ? [] : .frame)
                DuskLine()
            }
        }
    }

    private func open(_ card: MobileRadarCard) {
        store.selectedID = card.id
        withAnimation(animation) { opened = card.id }
    }

    private func review(_ card: MobileRadarCard, _ action: MobileRadarAction?) {
        if card.visualMock != nil || (card.decisionSheet == nil && card.actions.isEmpty) { open(card); return }
        choice = action
        decisionCard = card
    }

    private func detail(_ card: MobileRadarCard) -> some View {
        VStack(spacing: 10) {
            ScrollView {
                MobileConnectionNotice().padding(.horizontal, 15)
                MobileCardStageView(card: card, layout: .phone, onProof: { proof = $0 })
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            if card.isAnswerable(at: .now), card.visualMock == nil, card.decisionSheet != nil || !card.actions.isEmpty {
                MobileReviewButtons(card: card) { review(card, $0) }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2).padding(.horizontal, 12)
            }
            if !card.actions.contains(where: \.requiresInput) {
                MobileComposer(card: card, brief: brief).padding(.horizontal, 9)
            }
        }
        .padding(.top, 13).padding(.bottom, 14)
        .duskGlass(radius: 22, tint: Color(hex: 0x152F56, opacity: 0.36), urgent: card.isPendingDecision)
    }

    private func navigation(_ card: MobileRadarCard) -> some View {
        HStack(spacing: 5) {
            Button {
                withAnimation(animation) { opened = nil }
                brief.stop()
            } label: {
                Label("Veto", systemImage: "chevron.left").font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44).padding(.horizontal, 6).contentShape(Rectangle())
            }
            Spacer()
            MobileFreshnessPill()
            tools(card)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func focusControls(_ card: MobileRadarCard, _ cards: [MobileRadarCard]) -> some View {
        let index = cards.firstIndex(of: card) ?? 0
        return HStack(spacing: 3) {
            Button { store.selectedID = cards[index - 1].id } label: { circleIcon("chevron.left") }
                .disabled(index == 0).accessibilityLabel("Anterior")
            Text("\(index + 1) de \(cards.count)").font(.subheadline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
            Button { store.selectedID = cards[index + 1].id } label: { circleIcon("chevron.right") }
                .disabled(index + 1 >= cards.count).accessibilityLabel("Próxima")
            Spacer(minLength: 0)
            tools(card)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func tools(_ card: MobileRadarCard) -> some View {
        Group {
            ShareLink(item: card.title) { circleIcon("square.and.arrow.up") }.accessibilityLabel("Compartilhar título")
            Menu {
                Button("Prova", systemImage: "doc.text.magnifyingglass") { proof = MobileProofFocus(cardID: card.id, spans: []) }
                Button(brief.speakingCardID == card.id ? "Parar" : "Ouvir", systemImage: "speaker.wave.2") {
                    brief.toggle(card: card, spec: store.scenes[card.id]?.current.spec)
                }
                Button("Perguntar à IA", systemImage: "bubble.left") { chatCard = card }
                if card.canArchive && !card.isPendingDecision {
                    Button("Arquivar", systemImage: "archivebox") { Task { await store.setArchived(true, card: card) } }
                        .disabled(!store.writesEnabled)
                }
            } label: { circleIcon("ellipsis") }.accessibilityLabel("Mais opções")
        }
    }

    private func circleIcon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 17, weight: .semibold))
            .frame(width: 36, height: 36).duskGlass()
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
}

struct MobileFreshnessPill: View {
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        let label = status
        HStack(spacing: 6) {
            Circle().fill(store.connection == .live && store.snapshotIssue == nil ? Dusk.mint : Dusk.gold)
                .frame(width: 6, height: 6)
            ViewThatFits(in: .horizontal) {
                Text(label).fixedSize()
                Text(compact).lineLimit(1).minimumScaleFactor(0.75)
            }
            .font(.caption.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Dusk.navy.opacity(0.6), in: Capsule())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Conexão, \(label)")
        .accessibilityValue(age)
    }

    private var status: String {
        if store.snapshotIssue != nil && store.connection == .live { return "Mac conectado" }
        if store.connection == .reconnecting(attempt: 0) && store.lastAppliedAt == nil { return "Conectando…" }
        return store.connection.label
    }

    private var compact: String {
        if case .offline = store.connection { return "Sem conexão" }
        return status
    }

    private var age: String {
        guard store.connection != .live, let date = store.lastAppliedAt else { return "" }
        return Self.updated(date, now: .now)
    }

    static func updated(_ date: Date, now: Date) -> String {
        let value = MobileStatusLine.age(from: date, now: now)
        return value == "agora" ? "Atualizado agora" : "Atualizado há \(value)"
    }
}

private struct MobileConnectionNotice: View {
    @Environment(MobileRadarStore.self) private var store

    private var isOffline: Bool {
        if case .offline = store.connection { return true }
        return false
    }

    var body: some View {
        if store.connection != .live && (store.lastAppliedAt != nil || isOffline) {
            VStack(alignment: .leading, spacing: 6) {
                if let date = store.lastAppliedAt {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(MobileFreshnessPill.updated(date, now: context.date))
                            .font(.caption.weight(.semibold)).foregroundStyle(Dusk.gold)
                    }
                }
                if case .offline(let error) = store.connection {
                    Text(error.connectionHint).font(.subheadline).foregroundStyle(Dusk.secondary)
                    Button("Tentar de novo") { store.activate() }
                        .buttonStyle(DuskButtonStyle(compact: true))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .duskGlass()
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }
}

/// Thumb controls in the bottom safe area: Prova, Ouvir, Perguntar, Arquivar and the decision CTA.
struct MobileThumbDock: View {
    let card: MobileRadarCard
    let brief: MobileAudioBriefPlayer
    let onProof: () -> Void
    let onAsk: () -> Void
    let onDecide: () -> Void
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        VStack(spacing: MobileObsidian.Spacing.xs) {
            if card.isAnswerable(at: .now) {
                Button(action: onDecide) {
                    Label(card.decisionSheet.map { "Decidir \($0.items.count) itens" } ?? "Revisar e decidir",
                          systemImage: "hand.raised.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MobileActionButtonStyle(.primaryMint, fillWidth: true))
            }
            HStack(spacing: MobileObsidian.Spacing.xs) {
                dockButton("Prova", "doc.text.magnifyingglass", action: onProof)
                dockButton(brief.speakingCardID == card.id ? "Parar" : "Ouvir",
                           brief.speakingCardID == card.id ? "stop.fill" : "speaker.wave.2") {
                    brief.toggle(card: card, spec: store.scenes[card.id]?.current.spec)
                }
                dockButton("Perguntar", "bubble.left.and.text.bubble.right", action: onAsk)
                if card.canArchive && !card.isPendingDecision {
                    dockButton(store.pendingArchive.contains(card.id) ? "Arquivando" : "Arquivar", "archivebox") {
                        Task { await store.setArchived(true, card: card) }
                    }
                    .disabled(!store.writesEnabled || store.pendingArchive.contains(card.id))
                }
            }
        }
        .padding(.horizontal, MobileObsidian.Spacing.md)
        .padding(.top, MobileObsidian.Spacing.sm)
        .padding(.bottom, MobileObsidian.Spacing.xs)
        .background(MobileObsidian.canvas.opacity(0.96))
        .overlay(alignment: .top) { Rectangle().fill(MobileObsidian.divider).frame(height: 1) }
    }

    private func dockButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.body.weight(.semibold))
                Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .foregroundStyle(MobileObsidian.ink)
        .background(MobileObsidian.inset, in: RoundedRectangle(cornerRadius: MobileObsidian.Radius.sm, style: .continuous))
    }
}

struct MobileEmptyRadar: View {
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        if store.connection == .live && store.snapshotIssue == nil {
            ContentUnavailableView {
                Label("Nada precisa de você agora", systemImage: "checkmark.circle")
            } description: {
                Text("O Radar avisa quando algo mudar.")
            } actions: {
                Button("Atualizar") { store.requestRefresh() }
                    .buttonStyle(DuskButtonStyle())
            }
        } else {
            Spacer()
        }
    }
}

/// Decision input for the phone CTA: the Decision Sheet or the Hub's authorized actions.
struct MobileDecisionSheetContainer: View {
    let card: MobileRadarCard
    var choice: MobileRadarAction? = nil
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: MobileObsidian.Spacing.md) {
                    VStack(alignment: .leading, spacing: 8) {
                        MobileCardOverview(card: card)
                    }
                    .padding(14).duskGlass(urgent: card.isPendingDecision)
                    if let sheet = card.decisionSheet {
                        MobileDecisionSheetSection(card: card, sheet: sheet)
                    } else {
                        MobileDecisionPanel(choice: choice, card: card)
                    }
                }
                .padding(MobileObsidian.Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(MobileDusk())
            .navigationTitle("Decidir")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
        }
        .presentationDetents([.large])
        .presentationBackground { MobileDusk() }
        .tint(.white)
        .task { await store.loadEvidence(for: card) }
    }
}

// MARK: - iPad

struct MobilePadRadarView: View {
    let brief: MobileAudioBriefPlayer
    @Environment(MobileRadarStore.self) private var store

    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var proof: MobileProofFocus?
    @State private var chatCard: MobileRadarCard?
    @State private var decisionCard: MobileRadarCard?
    @State private var showQueue = false
    @State private var showSettings = false
    @State private var railFocus: [SpanRef] = []

    var body: some View {
        @Bindable var store = store
        NavigationSplitView(columnVisibility: $columns) {
            MobileQueueList(selection: $store.selectedID)
                .navigationTitle(store.statusLine)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showSettings = true } label: { Image(systemName: "gearshape") }
                            .accessibilityLabel("Ajustes")
                    }
                }
        } detail: {
            if let card = store.selectedCard {
                GeometryReader { proxy in
                    // Split View / Stage Manager: collapse the theater back to sheets when narrow.
                    if store.theaterMode && proxy.size.width >= 700 {
                        MobileTheaterView(card: card, size: proxy.size, railFocus: $railFocus, brief: brief)
                    } else {
                        ScrollView {
                            MobileCardStageView(card: card, layout: .pad,
                                                onProof: { proof = $0 })
                                .frame(maxWidth: .infinity)
                        }
                        .safeAreaInset(edge: .bottom) {
                            MobileThumbDock(card: card, brief: brief,
                                            onProof: { proof = MobileProofFocus(cardID: card.id, spans: []) },
                                            onAsk: { chatCard = card },
                                            onDecide: { decisionCard = card })
                                .frame(maxWidth: 700)
                        }
                    }
                }
                .background(MobileObsidian.canvas)
                .toolbar {
                    ToolbarItem(placement: .principal) { MobileFreshnessPill() }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            store.theaterMode.toggle()
                            columns = store.theaterMode ? .detailOnly : .all
                        } label: {
                            Label(store.theaterMode ? "Sair do Teatro" : "Teatro",
                                  systemImage: store.theaterMode ? "sidebar.left" : "rectangle.split.2x1")
                        }
                        .keyboardShortcut("t", modifiers: [.command, .shift])
                    }
                }
            } else {
                MobileEmptyRadar()
            }
        }
        .navigationSplitViewStyle(.balanced)
        .tint(MobileObsidian.emerald)
        .onChange(of: store.selectedID) { _, _ in railFocus = [] }
        .modifier(MobileSheets(proof: $proof, chatCard: $chatCard, decisionCard: $decisionCard,
                               showQueue: $showQueue, showSettings: $showSettings))
    }
}

/// Teatro Adaptativo: 65% canvas / decision sheet / mock compare, 35% verbatim proof rail,
/// and a decision footer welded to the bottom.
struct MobileTheaterView: View {
    let card: MobileRadarCard
    let size: CGSize
    @Binding var railFocus: [SpanRef]
    let brief: MobileAudioBriefPlayer
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                MobileCardStageView(card: card, layout: .pad,
                                    onProof: { railFocus = $0.spans })
            }
            .frame(width: size.width * 0.65)
            Rectangle().fill(MobileObsidian.divider).frame(width: 1)
            MobileProofRail(card: card, focus: railFocus)
                .frame(width: size.width * 0.35 - 1)
        }
        .safeAreaInset(edge: .bottom) {
            if card.isAnswerable(at: .now), card.decisionSheet == nil {
                MobileDecisionPanel(card: card)
                    .padding(MobileObsidian.Spacing.md)
                    .background(MobileObsidian.card)
                    .overlay(alignment: .top) { Rectangle().fill(MobileObsidian.hairline).frame(height: 1) }
            }
        }
    }
}

/// The 35% rail: the literal lines of the focused span(s), then the selectable dossier.
struct MobileProofRail: View {
    let card: MobileRadarCard
    let focus: [SpanRef]
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: MobileObsidian.Spacing.sm) {
                    Text("Prova")
                        .font(.headline)
                        .foregroundStyle(MobileObsidian.ink)
                    if let evidence = store.evidence[card.id] {
                        let document = IndexedSourceDocument(text: evidence.body)
                        ForEach(Array(focus.enumerated()), id: \.offset) { _, span in
                            VStack(alignment: .leading, spacing: MobileObsidian.Spacing.xxs) {
                                Text(document.slice(for: span).map { "“\($0)”" } ?? "Trecho ausente nesta revisão.")
                                    .foregroundStyle(MobileObsidian.ink)
                                    .textSelection(.enabled)
                                HStack {
                                    MobilePill(EpistemicTag.observed.label, role: EpistemicTag.observed.role)
                                    Text(span.lineLabel).font(.caption).foregroundStyle(MobileObsidian.muted)
                                }
                            }
                            .padding(MobileObsidian.Spacing.sm)
                            .mobileCardSurface()
                        }
                        Text("\(evidence.sourceLabel) · rev \(evidence.revision)")
                            .font(.caption)
                            .foregroundStyle(MobileObsidian.muted)
                        let focusedLines = Set(focus.flatMap { Array($0.startLine...max($0.startLine, $0.endLine)) })
                        ForEach(Array((document.messages.first?.lines ?? []).enumerated()), id: \.offset) { offset, line in
                            HStack(alignment: .firstTextBaseline, spacing: MobileObsidian.Spacing.xs) {
                                Text("\(offset + 1)").font(.caption2.monospacedDigit()).foregroundStyle(MobileObsidian.muted)
                                    .frame(minWidth: 26, alignment: .trailing)
                                Text(line.isEmpty ? " " : line)
                                    .font(.footnote.monospaced())
                                    .foregroundStyle(MobileObsidian.ink)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .background(focusedLines.contains(offset + 1) ? MobileObsidian.ActionRole.warning.surface : .clear)
                            .id(offset + 1)
                        }
                    } else {
                        Text(store.evidenceErrors[card.id] ?? "Lendo a prova…")
                            .foregroundStyle(MobileObsidian.muted)
                    }
                }
                .padding(MobileObsidian.Spacing.md)
            }
            .onChange(of: focus) { _, spans in
                if let line = spans.first?.startLine { withAnimation { proxy.scrollTo(line, anchor: .center) } }
            }
        }
        .background(MobileObsidian.canvas)
    }
}

// MARK: - Queue

struct MobileQueueList: View {
    @Binding var selection: UUID?
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        let cards = store.visibleCards
        List(selection: $selection) {
            let pending = cards.filter { $0.isPendingDecision }
            if !pending.isEmpty {
                Section("Decisões") {
                    ForEach(pending) { row($0).tag(Optional($0.id)) }
                }
            }
            Section("Atualizações") {
                ForEach(cards.filter { !$0.isPendingDecision }) { row($0).tag(Optional($0.id)) }
            }
            if !store.board.archived.isEmpty {
                Section("Arquivados") {
                    ForEach(store.board.archived.prefix(30)) { card in
                        HStack {
                            row(card)
                            Button("Restaurar") { Task { await store.setArchived(false, card: card) } }
                                .buttonStyle(MobileActionButtonStyle(.secondary))
                                .disabled(!store.writesEnabled)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(MobileDusk())
        .refreshable { if store.connection == .live { store.requestRefresh() } else { store.activate() } }
    }

    private func row(_ card: MobileRadarCard) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: MobileObsidian.Spacing.xs) {
                if card.isPendingDecision {
                    Image(systemName: "hand.raised.fill").foregroundStyle(MobileObsidian.amber).accessibilityLabel("Decisão")
                }
                Text(card.source).font(.caption.weight(.semibold)).foregroundStyle(MobileObsidian.muted)
                Spacer()
                Text(MobileStatusLine.age(from: card.updatedAt, now: .now)).font(.caption).foregroundStyle(MobileObsidian.muted)
            }
            Text(MobileCardReading(card: card).headline).font(.subheadline).foregroundStyle(MobileObsidian.ink).lineLimit(2)
        }
        .frame(minHeight: MobileObsidian.minTouch)
        .listRowBackground(Dusk.navy.opacity(0.42))
    }
}

struct MobileQueueSheet: View {
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            MobileQueueList(selection: $store.selectedID)
                .navigationTitle(store.statusLine)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } } }
                .onChange(of: store.selectedID) { _, _ in dismiss() }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground { MobileDusk() }
        .tint(.white)
    }
}

// MARK: - Settings

struct MobileSettingsSheet: View {
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    static func permission(_ scope: String) -> String {
        switch MobileScope(rawValue: scope) {
        case .radarRead: "ler o Radar"
        case .archiveWrite: "arquivar"
        case .decisionRespond: "responder"
        case .previewRead: "ver prévias"
        case .conversationSync: "sincronizar conversas"
        case .wakeRegister: "receber avisos"
        case nil: scope
        }
    }

    @State private var confirmUnpair = false
    @State private var m5Origin = ""
    @State private var m5Model = ""
    @State private var m5Token = ""
    @State private var m5Status: String?
    @State private var liveActivityOn = false
    @State private var hideCounts = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let pairing = store.pairing {
                        LabeledContent("Nome", value: pairing.hubName)
                        LabeledContent("Endereço", value: pairing.origin.host ?? "")
                        LabeledContent("Permissões", value: pairing.grantedScopes.map(Self.permission).joined(separator: ", "))
                        if let expires = pairing.expiresAt {
                            LabeledContent("Expira", value: expires.formatted(date: .abbreviated, time: .omitted))
                        }
                    }
                    LabeledContent("Assinatura", value: store.biometry.label)
                    if !store.biometry.canSign {
                        Text(MobileBiometryStatus.readOnlyMessage).font(.footnote).foregroundStyle(MobileObsidian.amber)
                    }
                } header: {
                    Text("Mac pareado").foregroundStyle(Dusk.muted)
                }
                .foregroundStyle(.white, Dusk.muted)
                .listRowBackground(Dusk.navy.opacity(0.65))
                Section {
                    Toggle("Radar na Ilha Dinâmica", isOn: $liveActivityOn)
                        .onChange(of: liveActivityOn) { _, on in
                            Task {
                                if on {
                                    await store.liveActivity.start(pending: store.pendingDecisionCount(),
                                                                   activeAgents: store.board.activeAgents,
                                                                   nextExpiry: store.board.active.compactMap(\.expiresAt).min())
                                } else {
                                    await store.liveActivity.stopByUser()
                                }
                            }
                        }
                    Toggle("Ocultar números na Tela Bloqueada", isOn: $hideCounts)
                        .onChange(of: hideCounts) { _, hide in store.liveActivity.hideCounts = hide }
                    if let reason = store.liveActivity.unavailableReason {
                        Text(reason).font(.footnote).foregroundStyle(MobileObsidian.amber)
                    }
                } header: {
                    Text("Atividade ao Vivo").foregroundStyle(Dusk.muted)
                } footer: {
                    Text("Mostra só contagens e horário. Nunca títulos, nomes ou links.").foregroundStyle(Dusk.muted)
                }
                .listRowBackground(Dusk.navy.opacity(0.65))
                Section {
                    DisclosureGroup("Avançado · IA privada") {
                        if let m5 = store.inference {
                            LabeledContent("M5 Max", value: m5.origin.host ?? "")
                            LabeledContent("Modelo", value: m5.modelID)
                        }
                        TextField("https://m5.tailnet.ts.net", text: $m5Origin,
                                  prompt: Text("https://m5.tailnet.ts.net").foregroundColor(Dusk.secondary))
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Modelo (ex.: qwen3.8-flash)", text: $m5Model,
                                  prompt: Text("Modelo (ex.: qwen3.8-flash)").foregroundColor(Dusk.secondary))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Token só de inferência", text: $m5Token,
                                  prompt: Text("Token só de inferência").foregroundColor(Dusk.secondary))
                        Button("Parear M5 Max") {
                            Task {
                                do {
                                    try await store.pairInference(originText: m5Origin, modelID: m5Model, token: m5Token)
                                    m5Status = "Pareado e respondendo."
                                    m5Token = ""
                                } catch let error as MobileHubError {
                                    m5Status = error.message
                                } catch {
                                    m5Status = "Endereço inválido. Use https://…ts.net."
                                }
                            }
                        }
                        .disabled(m5Origin.isEmpty || m5Model.isEmpty || m5Token.isEmpty)
                        if let m5Status { Text(m5Status).font(.footnote).foregroundStyle(MobileObsidian.muted) }
                        Text("Conexão direta com o M5 Max via Tailscale.").font(.footnote)
                    }
                }
                .listRowBackground(Dusk.navy.opacity(0.65))
                Section {
                    Button("Desparear este iPhone", role: .destructive) { confirmUnpair = true }
                        .foregroundStyle(MobileObsidian.ActionRole.destructive.ink)
                        .listRowBackground(MobileObsidian.ActionRole.destructive.surface)
                } footer: {
                    Text("Remove o acesso ao Mac e apaga as chaves, as provas e os rascunhos deste iPhone.").foregroundStyle(Dusk.muted)
                }
                .listRowBackground(Dusk.navy.opacity(0.65))
            }
            .scrollContentBackground(.hidden)
            .background(MobileDusk())
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } } }
            .confirmationDialog("Desparear este iPhone?", isPresented: $confirmUnpair, titleVisibility: .visible) {
                Button("Desparear", role: .destructive) {
                    Task {
                        await store.unpair()
                        dismiss()
                    }
                }
            } message: {
                Text("Para voltar, gere um novo QR no Mac.")
            }
        }
        .presentationBackground { MobileDusk() }
        .tint(.white)
        .onAppear {
            liveActivityOn = store.liveActivity.isRunning
            hideCounts = store.liveActivity.hideCounts
        }
    }
}

// MARK: - Banner

struct MobileBanner: View {
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        if let banner = store.banner {
            HStack(alignment: .firstTextBaseline, spacing: MobileObsidian.Spacing.sm) {
                Image(systemName: "info.circle.fill").foregroundStyle(MobileObsidian.amber)
                Text(banner).font(.subheadline).foregroundStyle(MobileObsidian.ink)
                Spacer(minLength: 0)
                Button { store.dismissBanner() } label: {
                    Image(systemName: "xmark").frame(width: MobileObsidian.minTouch, height: MobileObsidian.minTouch)
                }
                .foregroundStyle(MobileObsidian.muted)
                .accessibilityLabel("Fechar aviso")
            }
            .padding(.horizontal, MobileObsidian.Spacing.md)
            .background(MobileObsidian.ActionRole.warning.surface,
                        in: RoundedRectangle(cornerRadius: MobileObsidian.Radius.md, style: .continuous))
            .padding(.horizontal, MobileObsidian.Spacing.md)
            .padding(.top, MobileObsidian.Spacing.xs)
            .transition(.opacity)
            .accessibilityAddTraits(.isStaticText)
        }
    }
}
