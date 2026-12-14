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
        return VStack(spacing: 2) {
            Capsule().fill(Veto.mist.opacity(0.5)).frame(width: 38, height: 5).padding(.top, 4)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                Button(action: actions.close) {
                    Label("Veto", systemImage: "chevron.left").font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44).padding(.horizontal, 6).contentShape(Rectangle())
                }
                .accessibilityHint("Volta para a lista")
                Spacer(minLength: 0)
                Text("\(index) de \(cards.count)")
                    .font(.footnote.monospacedDigit().weight(.semibold)).foregroundStyle(Veto.mist)
                    .accessibilityLabel("Item \(index) de \(cards.count)")
                Spacer(minLength: 0)
                MobileFreshnessPill()
                ShareLink(item: card.title) { MobileCircleIcon(name: "square.and.arrow.up") }
                    .accessibilityLabel("Compartilhar título")
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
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
                MobileConnectionNotice()
                if item.isPendingDecision {
                    Label(item.isAnswerable(at: .now) ? "Precisa de você" : "Rodada expirada",
                          systemImage: item.isAnswerable(at: .now) ? "hand.raised.fill" : "clock.badge.xmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(item.isAnswerable(at: .now) ? Veto.coral : Veto.mist)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background((item.isAnswerable(at: .now) ? Veto.coral : Veto.mist).opacity(0.16), in: Capsule())
                        .padding(.horizontal, 15)
                }
                MobileCardStageView(card: item, layout: .phone, onProof: actions.proofSpans, onReadAll: { actions.readAll(item) })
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

/// Fixed under the thumb. Arquivar is always here, in the same corner; when the Mac would refuse it says why.
struct MobileReaderBar: View {
    let card: MobileRadarCard
    let brief: MobileAudioBriefPlayer
    let actions: MobileCardReader.Actions
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(spacing: 10) {
            if card.isAnswerable(at: .now), card.visualMock == nil, card.decisionSheet != nil || !card.actions.isEmpty {
                MobileReviewButtons(card: card) { actions.review(card, $0) }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            HStack(spacing: 6) {
                tool("Prova", "doc.text.magnifyingglass") { actions.proof(card) }
                let speaking = brief.speakingCardID == card.id
                tool(speaking ? "Parar" : "Ouvir", speaking ? "stop.fill" : "speaker.wave.2.fill") {
                    brief.toggle(card: card, spec: store.scenes[card.id]?.current.spec)
                }
                tool("Perguntar", "bubble.left.and.text.bubble.right.fill") { actions.ask(card) }
                archiveTool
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

    private var archiveTool: some View {
        let allowed = MobileThumbActions.archive(for: card) != nil
        return Button { actions.archive(card) } label: {
            VStack(spacing: 3) {
                Image(systemName: "archivebox.fill").font(.system(size: 18, weight: .semibold)).frame(height: 24)
                Text("Arquivar").font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(allowed ? Veto.darkInk : Veto.mist)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(allowed ? AnyShapeStyle(Veto.pearlFill) : AnyShapeStyle(Veto.ActionRole.secondary.surface.opacity(0.6)),
                        in: RoundedRectangle(cornerRadius: Veto.Radius.lg, style: .continuous))
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Arquivar")
        .accessibilityHint(allowed ? "Arquiva e mostra Desfazer por 5 segundos" : MobileThumbActions.archiveRefusal(for: card))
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
