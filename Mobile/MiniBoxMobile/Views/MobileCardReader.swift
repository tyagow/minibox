import SwiftUI

/// The open card: the whole screen, one item at a time.
/// - Swipe sideways: next or previous item. Pull down from the top: close.
/// - Bottom bar, always in the same place: the decision (when there is one), then Prova · Ouvir · Perguntar · Arquivar.
/// - VoiceOver: "Próximo item", "Item anterior", "Arquivar", "Fechar" and the escape gesture.
struct MobileCardReader: View {
    struct Actions {
        let close: () -> Void
        let proof: (MobileRadarCard) -> Void
        let readAll: (MobileRadarCard) -> Void
        let proofSpans: (MobileProofFocus) -> Void
        let ask: (MobileRadarCard) -> Void
        let review: (MobileRadarCard, MobileRadarAction?) -> Void
        /// Opens the reply sheet for a free-text answer ("Comentar").
        let comment: (MobileRadarCard, MobileRadarAction) -> Void
        let archive: (MobileRadarCard) -> Void
    }

    let cards: [MobileRadarCard]
    @Binding var current: UUID?
    let brief: MobileAudioBriefPlayer
    /// Embedded in Foco: no top bar and no pull-to-close (the Lista/Foco switch is the way out).
    let embedded: Bool
    let actions: Actions

    @Environment(MobileRadarStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pull: CGFloat = 0
    @State private var closing = false

    private var card: MobileRadarCard? {
        cards.first { $0.id == current } ?? cards.first
    }

    var body: some View {
        VStack(spacing: 0) {
            if !embedded, let card { topBar(card) }
            TabView(selection: $current) {
                ForEach(cards) { item in
                    page(item).tag(Optional(item.id))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .animation(reduceMotion ? nil : Veto.Motion.settle, value: current)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let card { MobileReaderBar(card: card, brief: brief, actions: actions) }
        }
        .offset(y: embedded || reduceMotion ? 0 : max(0, pull - 24) * 0.5)
        .background { if !embedded { VetoStage() } }
        .sensoryFeedback(.selection, trigger: current)
        .accessibilityAction(named: "Próximo item") { step(1) }
        .accessibilityAction(named: "Item anterior") { step(-1) }
        .accessibilityAction(.escape) { if !embedded { actions.close() } }
        // Full-screen reader: VoiceOver stays inside it, never on the list kept mounted below.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(embedded ? [] : .isModal)
    }

    private func step(_ delta: Int) {
        guard let card, let index = cards.firstIndex(of: card) else { return }
        let next = index + delta
        guard cards.indices.contains(next) else { return }
        withAnimation(reduceMotion ? nil : Veto.Motion.settle) { current = cards[next].id }
    }

    // MARK: Top bar

    private func topBar(_ card: MobileRadarCard) -> some View {
        let index = (cards.firstIndex(of: card) ?? 0) + 1
        return HStack(spacing: 6) {
            Button(action: actions.close) {
                Label("Veto", systemImage: "chevron.left").font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44).padding(.horizontal, 6).contentShape(Rectangle())
            }
            .accessibilityHint("Volta para a lista")
            Spacer(minLength: 0)
            if store.connection != .live || store.snapshotIssue != nil { MobileFreshnessPill() }
            Button { actions.readAll(card) } label: {
                Text("Ler tudo").font(.footnote.weight(.semibold)).foregroundStyle(Veto.mint)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .fixedSize()
            ShareLink(item: card.title) { MobileCircleIcon(name: "square.and.arrow.up") }
                .accessibilityLabel("Compartilhar título")
        }
        .overlay {
            Text("\(index) de \(cards.count)")
                .font(.footnote.monospacedDigit().weight(.semibold)).foregroundStyle(Veto.mist)
                .accessibilityLabel("Item \(index) de \(cards.count)")
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 10)
    }

    // MARK: Page

    private func page(_ item: MobileRadarCard) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GeometryReader { proxy in
                    Color.clear.preference(key: MobileReaderPullKey.self, value: proxy.frame(in: .named("page")).minY)
                }
                .frame(height: 0)
                MobileConnectionNotice().padding(.horizontal, 15)
                MobileCardStageView(card: item, layout: .phone, onProof: actions.proofSpans, onReadAll: { actions.readAll(item) },
                                    readAllInHeader: embedded)
            }
            .padding(.top, 6)
            .padding(.bottom, 24)
        }
        .coordinateSpace(name: "page")
        .scrollBounceBehavior(.always)
        .scrollIndicators(.hidden)
        .onPreferenceChange(MobileReaderPullKey.self) { offset in
            guard !embedded, item.id == current else { return }
            pull = max(0, offset)
            if offset > 110, !closing {
                closing = true
                actions.close()
            }
        }
    }
}

private struct MobileReaderPullKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

// MARK: - Bottom bar

/// Fixed under the thumb, the same structure for every card (A · Manchete):
/// - a decision: one full-width primary choice, the other choices side by side or stacked, "Mais" for the rest,
///   "Comentar" as a quiet field; then Prova · Ouvir · Perguntar · Arquivar (Arquivar asks before it drops the question);
/// - a decision sheet or visual review: one "Revisar" button that opens it;
/// - nothing to decide (an update, an expired round, a round without options): the state in words, then Arquivar
///   as the main button, then Prova · Ouvir · Perguntar.
struct MobileReaderBar: View {
    let card: MobileRadarCard
    let brief: MobileAudioBriefPlayer
    let actions: MobileCardReader.Actions
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.displayScale) private var scale

    var body: some View {
        let band = MobileThumbActions.band(for: card)
        let archiveIsMain = band == .archive
        VStack(spacing: 10) {
            if band == .decision {
                if let sheet = card.decisionSheet {
                    Button { actions.review(card, nil) } label: {
                        Label("Revisar \(sheet.items.count) \(sheet.items.count == 1 ? "decisão" : "decisões")",
                              systemImage: "checklist")
                    }
                    .buttonStyle(VetoButtonStyle(primary: true, tall: true))
                    .dynamicTypeSize(...MobileDecisionActionArea.maxTextSize)
                } else {
                    MobileDecisionActionArea(card: card,
                                             choose: { actions.review(card, $0) },
                                             comment: { actions.comment(card, $0) })
                }
            } else if archiveIsMain {
                MobileQuestionStatus(card: card)
                mainArchive
            }
            HStack(spacing: 6) {
                tool("Prova", "doc.text.magnifyingglass") { actions.proof(card) }
                let speaking = brief.speakingCardID == card.id
                tool(speaking ? "Parar" : "Ouvir", speaking ? "stop.fill" : "speaker.wave.2.fill") {
                    brief.toggle(card: card, spec: store.scenes[card.id]?.current.spec)
                }
                tool("Perguntar", "bubble.left.and.text.bubble.right.fill") { actions.ask(card) }
                if !archiveIsMain && band != .tools { archiveTool }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .background {
            Rectangle().fill(Veto.band).ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) { Rectangle().fill(Veto.hairline).frame(height: max(1 / scale, 0.5)) }
        }
    }

    /// A plain update has nothing to decide: archiving it is the main thing to do.
    private var mainArchive: some View {
        Button { actions.archive(card) } label: {
            Label("Arquivar", systemImage: "archivebox.fill")
                .font(.headline)
                .foregroundStyle(Veto.darkInk)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Capsule().fill(Veto.pearlFill))
                .overlay(Capsule().strokeBorder(Veto.ActionRole.primary.border, lineWidth: max(1 / scale, 0.5)))
                .contentShape(Capsule())
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityLabel("Arquivar")
        .accessibilityHint("Arquiva e mostra Desfazer por 5 segundos")
    }

    /// In the tool row Arquivar only appears beside an open decision: it works, and asks "Arquivar sem decidir?" first.
    private var archiveTool: some View {
        tool("Arquivar", "archivebox.fill") { actions.archive(card) }
            .accessibilityHint(MobileThumbActions.archiveHint(for: card))
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).frame(height: 24)
                Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Veto.ink)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Veto.ActionRole.secondary.surface, in: RoundedRectangle(cornerRadius: Veto.Radius.lg, style: .continuous))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }
}
