import SwiftUI

// iPhone Radar: read the point, decide, archive, move on, with one thumb.
// - List: native rows with swipes both ways. Swipe left = Arquivar (5 s to undo). Swipe right = the item's main
//   action: a decision's main choice opens its review (Face ID still signs), an update opens "Perguntar".
// - Open card: the whole screen, paged sideways through the list, pulled down to close, with a fixed bottom bar
//   that always holds Arquivar. Nothing is hidden behind a "…" menu (STYLE_GUIDE §6.1).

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
    @State private var commentTarget: MobileCommentTarget?
    @State private var showQueue = false
    @State private var showSettings = false
    @FocusState private var searchFocused: Bool
    @State private var searching = false
    @State private var query = ""

    private var animation: Animation? { Veto.Motion.settle(reduceMotion) }

    var body: some View {
        let cards = store.visibleCards
        let reading = opened.flatMap { id in cards.first { $0.id == id } } != nil
        ZStack {
            VStack(spacing: 6) {
                heading.padding(.horizontal, 18)
                if focus {
                    if !cards.isEmpty {
                        MobileCardReader(cards: cards, current: focusSelection(cards), brief: brief, embedded: true,
                                         actions: readerActions)
                    } else {
                        MobileConnectionNotice().padding(.horizontal, 18)
                        MobileEmptyRadar()
                        Spacer(minLength: 0)
                    }
                } else {
                    list(cards)
                    if let selected = store.selectedCard {
                        MobileComposer(card: selected, brief: brief, compact: true, searching: searching)
                            .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.bottom, 5)
            .opacity(reading ? 0 : 1)
            .allowsHitTesting(!reading)
            .accessibilityHidden(reading)

            if reading {
                MobileCardReader(cards: cards, current: $opened, brief: brief, embedded: false, actions: readerActions)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .overlay(alignment: .bottom) {
            MobileUndoBar().padding(.bottom, reading || focus ? 132 : 64).zIndex(2)
        }
        .foregroundStyle(Veto.ink)
        .tint(Veto.ink)
        .background(VetoStage())
        .buttonStyle(.plain)
        .modifier(MobileSheets(proof: $proof, chatCard: $chatCard, decisionCard: $decisionCard,
                               showQueue: $showQueue, showSettings: $showSettings, comment: $commentTarget,
                               choice: choice))
        .modifier(MobileArchiveConfirmation { card in performArchive(card, in: store.visibleCards, confirmed: true) })
        .onChange(of: store.selectedID) { _, id in
            store.prefetchAround(id)
            if showQueue && !focus { opened = id }
        }
        .onChange(of: opened) { _, id in
            if let id { store.selectedID = id; store.notifications.clear(id) } else { brief.stop() }
        }
        .onChange(of: store.route) { _, route in follow(route) }
        .onAppear { follow(store.route) }
        .sensoryFeedback(.selection, trigger: focus)
        .sensoryFeedback(.selection, trigger: decisionCard?.id) { _, id in id != nil }
        .sensoryFeedback(.success, trigger: store.archiveUndo?.id) { _, id in id != nil }
        .sensoryFeedback(.warning, trigger: store.notice) { _, text in text != nil }
        .onChange(of: cards.map(\.id)) { _, ids in
            if let opened, !ids.contains(opened), store.archiveUndo?.card.id != opened { self.opened = nil }
        }
        #if DEBUG
        .onAppear {
            guard store.fixtureMode else { return }
            switch MobileRadarFixtures.screen {
            case "focus": focus = true
            case "card", "long", "fourActions", "thread", "actions2", "actions4", "actions6", "expired", "noOptions":
                opened = cards.first?.id
            case "comment":
                if let card = cards.first, let action = card.actions.first(where: \.requiresInput) {
                    opened = card.id
                    Task { try? await Task.sleep(for: .seconds(1)); commentTarget = MobileCommentTarget(card: card, action: action) }
                }
            case "reply":
                if let card = cards.first(where: { $0.actions.contains(where: \.requiresInput) }),
                   let action = card.actions.first(where: \.requiresInput) {
                    commentTarget = MobileCommentTarget(card: card, action: action)
                }
            case "archiveConfirm":
                if let card = cards.first(where: { $0.isAnswerable(at: .now) }) {
                    opened = card.id
                    Task { try? await Task.sleep(for: .seconds(1)); performArchive(card, in: cards) }
                }
            case "chat": chatCard = cards.first
            case "markdown":
                if let first = cards.first {
                    opened = first.id
                    proof = MobileProofFocus(cardID: first.id, spans: [], reading: true)
                }
            case "update": opened = cards.first { !$0.isPendingDecision && $0.summary != nil }?.id
            case "decide":
                if let card = cards.first(where: { $0.actions.contains { $0.requiresHold } }) {
                    opened = card.id
                    choice = card.actions.first { $0.requiresHold }
                    Task { try? await Task.sleep(for: .seconds(1)); decisionCard = card }
                }
            case "undo":
                if let card = cards.first(where: { !$0.isPendingDecision }) { store.archive(card) }
            case "cardUndo":
                if let card = cards.first(where: { !$0.isPendingDecision }) {
                    opened = card.id
                    Task { try? await Task.sleep(for: .seconds(1)); performArchive(card, in: cards) }
                }
            default: break
            }
        }
        #endif
    }

    // MARK: Actions shared by the list, the reader and notifications

    private var readerActions: MobileCardReader.Actions {
        MobileCardReader.Actions(
            close: { withAnimation(animation) { opened = nil } },
            proof: { proof = MobileProofFocus(cardID: $0.id, spans: []) },
            readAll: { proof = MobileProofFocus(cardID: $0.id, spans: [], reading: true) },
            proofSpans: { proof = $0 },
            ask: { chatCard = $0 },
            review: { card, action in review(card, action) },
            comment: { card, action in commentTarget = MobileCommentTarget(card: card, action: action) },
            archive: { card in performArchive(card, in: store.visibleCards) })
    }

    private func focusSelection(_ cards: [MobileRadarCard]) -> Binding<UUID?> {
        Binding(get: { store.selectedCard?.id ?? cards.first?.id }, set: { store.selectedID = $0 })
    }

    private func perform(_ action: MobileThumbAction, _ card: MobileRadarCard) {
        // The composer's context follows the row the user acts on.
        if action.intent != .archive { store.selectedID = card.id }
        switch action.intent {
        case .archive: performArchive(card, in: store.visibleCards)
        case .review(let id): review(card, card.actions.first { $0.id == id })
        case .open: open(card)
        case .ask: chatCard = card
        }
    }

    /// Archive keeps the reader open on the neighbor, so the next item is one glance away.
    private func performArchive(_ card: MobileRadarCard, in cards: [MobileRadarCard], confirmed: Bool = false) {
        let index = cards.firstIndex(where: { $0.id == card.id })
        let neighbor = index.flatMap { i in cards.indices.contains(i + 1) ? cards[i + 1] : (i > 0 ? cards[i - 1] : nil) }
        guard store.archive(card, confirmed: confirmed) else { return }
        if opened == card.id {
            withAnimation(animation) { opened = neighbor?.id }
        }
    }

    private func follow(_ route: MobileRoute?) {
        guard let route, let card = store.visibleCards.first(where: { $0.id == route.cardID }) else { return }
        store.route = nil
        focus = false
        searching = false
        opened = card.id
        if case .review(let id) = route.intent {
            review(card, card.actions.first { $0.id == id })
        }
    }

    private func open(_ card: MobileRadarCard) {
        store.selectedID = card.id
        withAnimation(animation) { opened = card.id }
    }

    private func review(_ card: MobileRadarCard, _ action: MobileRadarAction?) {
        store.selectedID = card.id
        if card.visualMock != nil || !card.isAnswerable(at: .now) { open(card); return }
        // A free-text answer gets the reply sheet, never a field squeezed among the buttons.
        if let action, action.requiresInput, card.decisionSheet == nil {
            commentTarget = MobileCommentTarget(card: card, action: action)
            return
        }
        choice = action
        decisionCard = card
    }

    // MARK: List

    private func list(_ cards: [MobileRadarCard]) -> some View {
        let matches = cards.filter { query.isEmpty || [$0.title, $0.source, $0.summary ?? ""].joined(separator: " ").localizedCaseInsensitiveContains(query) }
        let pending = matches.filter(\.isPendingDecision)
        let articles = matches.filter { !$0.isPendingDecision && !$0.isFiltered }
        let cut = matches.filter(\.isFiltered)
        return ScrollViewReader { proxy in List {
            MobileConnectionNotice().radarRow()
            if searching {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(Veto.mist)
                    TextField("Buscar no Radar", text: $query,
                              prompt: Text("Buscar no Radar").foregroundColor(Veto.mist))
                        .accessibilityLabel("Buscar no Radar")
                        .focused($searchFocused)
                        .onAppear { searchFocused = true }
                }
                .padding(.horizontal, 14).frame(minHeight: 48).vetoGlass(radius: 24, fill: Veto.band)
                .radarRow()
            }
            if cards.isEmpty {
                MobileEmptyRadar().radarRow()
            } else if matches.isEmpty {
                Text("Nenhum resultado. Tente outro nome ou assunto.")
                    .foregroundStyle(Veto.mist).padding(.vertical, 12).radarRow()
            } else {
                if !pending.isEmpty {
                    sectionHeader("Precisa de você", expanded: $decisions)
                    if decisions || !query.isEmpty {
                        ForEach(pending) { card in
                            MobileDecisionRow(card: card, open: { open(card) }, review: { review(card, $0) })
                                .swipes(card, perform: perform)
                                .radarRow(vertical: 5)
                        }
                    }
                }
                if !articles.isEmpty {
                    sectionHeader("Vale saber", expanded: $news)
                    if news || !query.isEmpty { updates(articles) }
                }
                if !cut.isEmpty {
                    sectionHeader("Filtradas", expanded: $filtered, count: cut.count)
                    if filtered || !query.isEmpty { updates(cut) }
                }
                Color.clear.frame(height: 24).radarRow().id("radar.end")
            }
        }
        .onChange(of: filtered) { _, open in
            // The last section opens below the fold: bring its rows into view.
            guard open, query.isEmpty else { return }
            withAnimation(animation) { proxy.scrollTo("radar.end", anchor: .bottom) }
        }
        }
        .listStyle(.plain)
        .accessibilityHidden(opened != nil)   // the List's cells ignore the stack's flag below the reader
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { if store.connection == .live { store.requestRefresh() } else { store.activate() } }
    }

    @ViewBuilder private func updates(_ cards: [MobileRadarCard]) -> some View {
        ForEach(cards) { card in
            MobileNewsRow(card: card) { open(card) }
                .swipes(card, perform: perform)
                .radarRow(vertical: 3)
        }
    }

    @ViewBuilder private func sectionHeader(_ title: String, expanded: Binding<Bool>, count: Int? = nil,
                                            urgent: Bool = false) -> some View {
        let shown = expanded.wrappedValue || !query.isEmpty
        Group {
            if !query.isEmpty {
                Text(title).font(.headline).foregroundStyle(Veto.ink).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            } else {
                Button {
                    withAnimation(animation) { expanded.wrappedValue.toggle() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Veto.mist)
                            .rotationEffect(.degrees(shown ? 90 : 0)).frame(width: 14)
                        Text(title).font(.headline).foregroundStyle(Veto.ink)
                        if let count { badge(count, urgent: urgent) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .contentShape(Rectangle())
                }
                .accessibilityValue(shown ? "Expandida" : "Recolhida")
            }
        }
        .radarRow(vertical: 2)
    }

    // MARK: Heading

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu {
                    Button("Fila e arquivados", systemImage: "tray.full") { showQueue = true }
                    Button("Ajustes", systemImage: "gearshape") { showSettings = true }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Veto.coral)
                            .frame(width: 32, height: 32).vetoGlass(radius: 10, fill: Veto.band)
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
                    MobileCircleIcon(name: searching ? "xmark" : "magnifyingglass")
                }.accessibilityLabel(searching ? "Fechar busca" : "Buscar")
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            let count = store.pendingDecisionCount()
            HStack(spacing: 4) {
                HStack(spacing: 8) {
                    Text("Radar").font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.65)
                    if count > 0 { badge(count, urgent: true) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(count == 1 ? "Radar, uma decisão precisa de você" : "Radar, \(count) decisões precisam de você")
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
                        .foregroundStyle(focus == value ? Veto.darkInk : Veto.ink)
                        .padding(.horizontal, 12)
                        .frame(minWidth: 68, minHeight: 38)
                        .background {
                            if focus == value {
                                Capsule().fill(Veto.pearlFill)
                                    .matchedGeometryEffect(id: "mode", in: geometry, properties: reduceMotion ? [] : .frame)
                            }
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityAddTraits(focus == value ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3).vetoGlass(radius: 24, fill: Veto.band)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func badge(_ count: Int, urgent: Bool) -> some View {
        Text("\(count)").font(.footnote.bold()).foregroundStyle(urgent ? Veto.darkInk : Veto.ink)
            .padding(.horizontal, 7).frame(minWidth: 22, minHeight: 22)
            .background(urgent ? Veto.coral : Veto.ActionRole.secondary.surface, in: Capsule())
    }
}

// MARK: - Row chrome and swipes

private extension View {
    /// A Radar row in a plain List: no separator, no system background, the glass draws itself.
    func radarRow(vertical: CGFloat = 4) -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: vertical, leading: 16, bottom: vertical, trailing: 16))
    }

    /// Swipe right = main action, swipe left = Arquivar. Full swipe commits; VoiceOver lists both as actions.
    func swipes(_ card: MobileRadarCard, perform: @escaping (MobileThumbAction, MobileRadarCard) -> Void) -> some View {
        let main = MobileThumbActions.main(for: card)
        let archive = MobileThumbActions.archive(for: card)
        return swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { perform(main, card) } label: { Label(main.label, systemImage: main.symbol) }
                .buttonStyle(.automatic)   // the screen's .plain style turns List swipe actions off
                .tint(card.isAnswerable(at: .now) ? Veto.needsYouFill : Veto.actionFill)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if let archive {
                Button { perform(archive, card) } label: { Label(archive.label, systemImage: archive.symbol) }
                    .buttonStyle(.automatic)
                    .tint(Veto.archiveFill)
            }
        }
    }
}

struct MobileCircleIcon: View {
    let name: String
    var body: some View {
        Image(systemName: name).font(.system(size: 17, weight: .semibold))
            .frame(width: 38, height: 38).vetoGlass(radius: 19, fill: Veto.band)
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
}

// MARK: - Undo bar

/// "Arquivado · Desfazer" for 5 s, or a short notice, in one glass capsule above the thumb.
struct MobileUndoBar: View {
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let undo = store.archiveUndo {
                HStack(spacing: 12) {
                    Image(systemName: "archivebox.fill").foregroundStyle(Veto.mint)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Arquivado").font(.subheadline.weight(.semibold))
                        Text(MobileCardReading.lines(undo.card.title).first ?? undo.card.source)
                            .font(.caption).foregroundStyle(Veto.mist).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button { store.undoArchive() } label: {
                        Text("Desfazer").font(.subheadline.weight(.bold)).foregroundStyle(Veto.darkInk)
                            .padding(.horizontal, 14).frame(minHeight: 36)
                            .background(Veto.mint, in: Capsule())
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Desfazer arquivar")
                    .sensoryFeedback(.selection, trigger: store.archiveUndo == nil)
                }
                .id(undo.id)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Arquivado, \(undo.card.source)")
            } else if let notice = store.notice {
                HStack(spacing: 10) {
                    Image(systemName: "hand.raised.fill").foregroundStyle(Veto.coral)
                    Text(notice).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { store.dismissNotice() } label: {
                        Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Veto.mist)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Fechar aviso")
                }
            }
        }
        .foregroundStyle(Veto.ink)
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 4)
        .frame(maxWidth: 520)
        .background {
            if store.archiveUndo != nil || store.notice != nil {
                Capsule().fill(Veto.band).overlay(Capsule().strokeBorder(Veto.rim, lineWidth: 1))
                    .shadow(color: Veto.shadow, radius: 16, y: 8)
            }
        }
        .padding(.horizontal, 14)
        .animation(reduceMotion ? nil : Veto.Motion.pop, value: store.archiveUndo?.id)
        .animation(reduceMotion ? nil : Veto.Motion.pop, value: store.notice)
        .onChange(of: store.archiveUndo?.id) { _, id in
            if id != nil { UIAccessibility.post(notification: .announcement, argument: "Arquivado. Desfazer disponível por 5 segundos.") }
        }
    }
}
