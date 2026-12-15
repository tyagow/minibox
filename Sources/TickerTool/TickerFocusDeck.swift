import MiniBoxCore
import SwiftUI

/// Keep the feed's order within each priority. Only an explicit choice overrides the lead.
struct TickerFocusOrder {
    /// A row of small cards under the deck: one section the deck does not hold.
    struct Shelf: Identifiable {
        let section: TickerRadarSection
        let items: [TickerItem]
        var id: Int { section.rawValue }
    }

    let items: [TickerItem]
    /// The section the deck holds: questions first, then what the user asked for, then reports.
    let section: TickerRadarSection
    /// The sections under the deck, in the Lista's order ("Pedidos por você", then "Vale saber").
    let shelves: [Shelf]
    let index: Int

    /// Every item on a shelf, in shelf order.
    var news: [TickerItem] { shelves.flatMap(\.items) }
    /// True when the deck holds questions.
    var decides: Bool { section == .needsYou }

    /// `beingRead`: a report the private AI has not judged yet waits off the Foco. Shown at once, it vanished a
    /// second later whenever the reading called it noise (Tiago, 2026-12-15: "card aparecendo rápido e some").
    /// Sections follow `TickerRadarSection`, the Lista's own rule, so an item has one section name in both modes.
    init(_ visible: [TickerItem], selection: UUID?, placement: (TickerItem) -> TickerPlacement,
         beingRead: (TickerItem) -> Bool = { _ in false }) {
        let visible = visible.filter { $0.hasPendingInteraction || !beingRead($0) }
        let bySection = Dictionary(grouping: visible) { (item: TickerItem) -> TickerRadarSection in
            TickerRadarSection.of(item, placement: placement(item))
        }
        let deck: TickerRadarSection
        if bySection[.needsYou] != nil { deck = .needsYou } else if bySection[.requests] != nil { deck = .requests } else { deck = .goodToKnow }
        section = deck
        var below: [Shelf] = []
        for shelf in [TickerRadarSection.requests, .goodToKnow] where shelf.rawValue > deck.rawValue {
            if let cards = bySection[shelf] { below.append(Shelf(section: shelf, items: cards)) }
        }
        shelves = below
        let front: [TickerItem] = bySection[deck] ?? []
        items = deck == .needsYou ? Self.ranked(front) : front
        index = items.firstIndex { $0.id == selection } ?? 0
    }

    /// Questions with buttons first, then by priority.
    private static func ranked(_ decisions: [TickerItem]) -> [TickerItem] {
        decisions.sorted { (a: TickerItem, b: TickerItem) -> Bool in
            if a.hasPendingInteraction != b.hasPendingInteraction { return a.hasPendingInteraction }
            return a.priority.sortRank < b.priority.sortRank
        }
    }

    /// The deck's own section name, on the line of the lens segment (Mock D).
    var title: String { section.title }

    func item(at offset: Int) -> TickerItem? {
        guard !items.isEmpty else { return nil }
        return items[(index + offset + items.count) % items.count]
    }

    var layers: [TickerItem] {
        guard let front = item(at: 0) else { return [] }
        return [front, items.count > 1 ? item(at: 1) : nil, items.count > 2 ? item(at: -1) : nil].compactMap { $0 }
    }
}

struct TickerFocusDeck: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var navigating: Bool
    @FocusState private var focusedWing: UUID?
    @State private var hoveredWing: UUID?
    @FocusState private var focusedMask: UUID?
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    /// Builds the fixed line above the cards from the deck's heading (W16S): the surface sets the heading beside its
    /// lens segment, so the section name, the pager and the lenses share one line, as in Mock D, and only the cards
    /// and shelves scroll, below that line. Without a band the heading line stands alone.
    let band: (AnyView) -> AnyView

    init(controller: TickerHUDController, palette: TickerHUDPalette, band: @escaping (AnyView) -> AnyView = { $0 }) {
        self.controller = controller
        self.palette = palette
        self.band = band
    }

    var body: some View {
        let order = controller.focusOrder
        GeometryReader { proxy in
            let compact = proxy.size.height < max(640, 520 * metrics.text)
            let margin: CGFloat = proxy.size.width < 1200 ? 20 : 32
            VStack(spacing: 0) {
                band(AnyView(headingLine(order, margin: margin)))
                GeometryReader { inner in
                    scroller(order, size: inner.size, margin: margin, compact: compact)
                }
                .tickerRadarFrame("deck.scroll")
            }
        }
        .foregroundStyle(.white)
        .focusable().focusEffectDisabled().focused($navigating)
        .onChange(of: controller.commandOpen, initial: true) { _, open in navigating = !open }
        .onKeyPress(.leftArrow) { move(order, by: 1) }
        .onKeyPress(.rightArrow) { move(order, by: -1) }
        .onKeyPress(keys: [.return, .escape], phases: .down) { press in
            guard navigating, press.modifiers.isEmpty else { return .ignored }
            return handlePreviewKey(press.key)
        }
    }

    // Return opens the reading. Only an explicit choice inside the card may send a reply.
    func handlePreviewKey(_ key: KeyEquivalent) -> KeyPress.Result {
        guard !controller.commandOpen, controller.state.selectedItemID == nil else { return .ignored }
        switch key {
        case .return:
            guard let item = controller.focusOrder.item(at: 0) else { return .ignored }
            controller.open(item)
        case .escape:
            guard controller.focusPreviewID != nil else { return .ignored }
            controller.focusPreviewID = nil
        default: return .ignored
        }
        return .handled
    }

    private func move(_ order: TickerFocusOrder, by step: Int) -> KeyPress.Result {
        guard order.items.count > 1, !controller.commandOpen else { return .ignored }
        controller.focusPreviewID = order.item(at: step)?.id
        navigating = true
        return .handled
    }

    private func title(_ name: String) -> some View {
        Text(name).font(metrics.font(23, weight: .medium))
            .foregroundStyle(RadarGlass.secondary).shadow(color: .black.opacity(0.5), radius: 2, y: 1)
    }

    /// The cards and the shelves: the only part of the deck that scrolls, under the heading line.
    private func scroller(_ order: TickerFocusOrder, size: CGSize, margin: CGFloat, compact: Bool) -> some View {
        let spacing: CGFloat = compact ? 8 : 16
        let inset: CGFloat = compact ? 8 : 28
        let width = max(1, size.width - 2 * margin)
        return ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                if order.items.isEmpty {
                    let filtered = !controller.state.pinnedFilters.isEmpty || controller.browsing
                    if !filtered, controller.archiveHandoff == .allRead {
                        TickerAllReadView().frame(maxHeight: .infinity)
                            .transition(.opacity)
                    } else {
                        TickerRadarEmpty(title: TickerRadarChrome.emptyTitle(filtered: filtered))
                            .frame(maxHeight: .infinity)
                    }
                } else {
                    if order.news.isEmpty { Spacer(minLength: 0) }
                    cards(order, width: width)
                        .overlay(alignment: .top) { arrival(order) }
                        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle,
                                   value: order.item(at: 0)?.id)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: controller.archiveHandoff)
                    Spacer(minLength: 0)
                }
                ForEach(order.shelves) { shelf in
                    shelfView(shelf, width: width, spacing: spacing)
                }
            }
            .frame(width: width, alignment: .leading)
            .frame(minHeight: max(0, size.height - inset - spacing))
            .padding(.top, spacing).padding(.bottom, inset)
            .padding(.horizontal, margin)
        }
        .scrollBounceBehavior(.basedOnSize)
        // The top fade starts under the heading line; text never ends on a hard cut above the composer (W16Q).
        .tickerRadarEdgeFade()
    }

    /// The heading's height: one control line, the lens segment's height, so the pager sits level with the section
    /// name and both sit level with the lenses.
    static func headingHeight(_ metrics: MiniBoxScaleMetrics) -> CGFloat {
        metrics.controlHeight(30) + 2 * metrics.space(3)
    }

    /// The heading at the deck's margin, or nothing when the deck is empty.
    @ViewBuilder private func headingLine(_ order: TickerFocusOrder, margin: CGFloat) -> some View {
        if !order.items.isEmpty { heading(order).padding(.leading, margin) }
    }

    /// One line, as in Mock D: the section name, then the pager. When the line has no room beside the lenses the
    /// pager drops under the name. The keys live in the tooltips, not in a sentence.
    private func heading(_ order: TickerFocusOrder) -> some View {
        let many = order.items.count > 1
        let keys = many ? "← → passa · Return abre" : "Return abre"
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.space(12)) {
                title(order.title).lineLimit(1).fixedSize().help(keys).accessibilityHint(keys)
                if many { pager(order, keys: keys) }
            }
            VStack(alignment: .leading, spacing: metrics.space(4)) {
                title(order.title).lineLimit(1).minimumScaleFactor(0.8).help(keys).accessibilityHint(keys)
                if many { pager(order, keys: keys).fixedSize() }
            }
        }
        .frame(minHeight: Self.headingHeight(metrics))
    }

    private func pager(_ order: TickerFocusOrder, keys: String) -> some View {
        HStack(spacing: 4) {
            MiniBoxBarButton(icon: "chevron.left", "Item à esquerda", keycap: "←") { _ = move(order, by: 1) }
            Text("\(order.index + 1) de \(order.items.count)").monospacedDigit()
                .font(metrics.font(.body)).foregroundStyle(RadarGlass.secondary)
                .help(keys)
            MiniBoxBarButton(icon: "chevron.right", "Item à direita", keycap: "→") { _ = move(order, by: -1) }
        }
        .background(RadarGlass.row, in: Capsule())
    }

    /// Below this width the front card uses smaller type, so the title, the numbers and every answer fit.
    static let tightWidth: CGFloat = 600
    /// Below this width a side card would show only an empty edge, so the deck shows the front card alone.
    /// From here on each side keeps at least 140 pt, enough to read the next item's title.
    static let sideCardWidth: CGFloat = 800

    /// The layers the deck draws at this width. A narrow deck shows the front card alone; ← → still pass between items.
    static func shownLayers(_ order: TickerFocusOrder, width: CGFloat, text: CGFloat) -> [TickerItem] {
        width < sideCardWidth * max(1, text) ? Array(order.layers.prefix(1)) : order.layers
    }

    private func cards(_ order: TickerFocusOrder, width: CGFloat) -> some View {
        let narrow = width < Self.sideCardWidth * max(1, metrics.text)
        let tight = width < Self.tightWidth * metrics.text
        let compact = width < 960 * metrics.text
        // Leave room for the actions and the three figures before showing full side previews.
        let typeFactor: CGFloat = width < 720 * metrics.text ? 0.80 : (compact ? 0.90 : 1)
        let scale = MiniBoxScaleMetrics(text: max(min(metrics.text, 1), metrics.text * typeFactor),
                                        density: compact ? .compact : metrics.density)
        let frontWidth = narrow ? width : min(width * 0.60, max(520 * scale.text, width * 0.50))
        let exposed = (width - frontWidth) / 2
        let wingWidth = max(exposed + 18, frontWidth * 0.625)
        let wingScale: CGFloat = exposed < 240 ? 0.78 : 0.86
        let layers = Self.shownLayers(order, width: width, text: metrics.text)
        return ZStack {
            ForEach(layers) { item in
                let front = item.id == layers.first?.id
                let side: CGFloat = front ? 0 : item.id == order.item(at: 1)?.id ? -1 : 1
                let size: CGFloat = front ? 1 : wingScale
                let rim = RoundedRectangle(cornerRadius: scale.corner(32), style: .continuous)
                TickerRadarRow(controller: controller, palette: palette, item: item, layout: front ? .front : .wing,
                               wingOverlap: side * (wingWidth - exposed) / size, tight: tight)
                    .environment(\.miniboxScale, scale)
                    .disabled(!front).allowsHitTesting(front).accessibilityHidden(!front)
                .frame(width: front ? frontWidth : wingWidth / size)
                .overlay {
                    // The whole preview only brings the card forward. It cannot send a reply.
                    if !front {
                        Button {
                            controller.focusPreviewID = item.id
                            navigating = true
                        } label: {
                            rim.strokeBorder(focusedWing == item.id || hoveredWing == item.id ? RadarGlass.amber : .clear, lineWidth: 2)
                                .contentShape(rim)
                        }
                        .buttonStyle(.plain).focusEffectDisabled().focused($focusedWing, equals: item.id)
                        .accessibilityLabel("Ver " + controller.line(item))
                    }
                }
                .overlay(alignment: Self.maskCorner(side: side)) { mask(item, front: front, side: side) }
                // The whole side card, its mask included, so the mask stays while the pointer moves onto it.
                .onHover { inside in if !front { hoveredWing = inside ? item.id : (hoveredWing == item.id ? nil : hoveredWing) } }
                .mask { wingMask(side: side, fade: Self.wingFade(wingWidth: wingWidth, exposed: exposed, size: size)) }
                .scaleEffect(size)
                .rotationEffect(.degrees(Double(-side * 2)))
                .offset(x: side * (width - wingWidth) / 2)
                .zIndex(front ? 1 : 0)
                // W16X: an archived card leaves upward and fades; the next one rises into place.
                .transition(Self.cardTransition(reduceMotion: reduceMotion))
            }
        }
        .frame(width: width)
    }

    /// Where a card's Teatro mask sits (W16W): the front card's free lower corner, beside its metadata line; a side
    /// card's outer upper corner, the part that is never under the front card.
    nonisolated static func maskCorner(side: CGFloat) -> Alignment {
        side == 0 ? .bottomTrailing : side < 0 ? .topLeading : .topTrailing
    }

    /// The Teatro mask (`TickerTheaterEntry.cardName`) on a Foco card: always on the front card; on a side card while it is hovered or focused.
    @ViewBuilder private func mask(_ item: TickerItem, front: Bool, side: CGFloat) -> some View {
        let shown = front || hoveredWing == item.id || focusedWing == item.id || focusedMask == item.id
        TickerTheaterCardMask(controller: controller, item: item)
            .focused($focusedMask, equals: item.id)
            .padding(front ? .trailing : side < 0 ? .leading : .trailing, front ? 26 : 22)
            .padding(front ? .bottom : .top, front ? 24 : 22)
            .opacity(shown ? 1 : 0).allowsHitTesting(shown)
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: shown)
    }

    /// The card that leaves after Arquivar lifts and fades; a card that arrives grows from slightly smaller.
    /// With Reduce Motion both only fade.
    static func cardTransition(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.94)),
                           removal: .opacity.combined(with: .offset(y: -40)).combined(with: .scale(scale: 0.96)))
    }

    /// "Próximo · 2 de 5 · de Agente Exemplo" on the front card's top edge for a moment after Arquivar (W16X).
    /// It sits over the card's rim, so nothing below it moves when it comes or goes.
    @ViewBuilder private func arrival(_ order: TickerFocusOrder) -> some View {
        if case .next(let id, _, _, _)? = controller.archiveHandoff, id == order.item(at: 0)?.id,
           let label = controller.archiveHandoff?.label {
            TickerArchiveArrivalLabel(text: label)
                .offset(y: -metrics.controlHeight(30) / 2)
                .transition(.opacity)
                .zIndex(2)
        }
    }

    /// How a side card fades under the glass front card, in the side card's own (unscaled) points:
    /// solid from its outer edge to `solid`, then a `fade` to clear. Nothing of it shows through the front card's glass
    /// as a second frame (W16P), and the fade starts only under the front card, so the readable part stays whole.
    static func wingFade(wingWidth: CGFloat, exposed: CGFloat, size: CGFloat) -> (solid: CGFloat, fade: CGFloat, clear: CGFloat) {
        let width = wingWidth / size
        let under = max(0, (wingWidth - exposed) / size)
        let fade = min(under, 52 / size)
        let solid = max(0, width - under + min(12 / size, under - fade))
        return (solid, fade, max(0, width - solid - fade))
    }

    /// The mask of a side card. It reaches 40 pt past the card on every side but the front one, so its shadow stays.
    @ViewBuilder private func wingMask(side: CGFloat, fade: (solid: CGFloat, fade: CGFloat, clear: CGFloat)) -> some View {
        if side == 0 {
            Color.black.padding(-40)
        } else {
            let gradient = LinearGradient(colors: [.black, .clear], startPoint: side < 0 ? .leading : .trailing,
                                          endPoint: side < 0 ? .trailing : .leading)
            HStack(spacing: 0) {
                if side < 0 {
                    Color.black
                    gradient.frame(width: fade.fade)
                    Color.clear.frame(width: fade.clear + 40)
                } else {
                    Color.clear.frame(width: fade.clear + 40)
                    gradient.frame(width: fade.fade)
                    Color.black
                }
            }
            .padding(-40)
        }
    }

    /// One section under the deck, named as in the Lista ("Pedidos por você", "Vale saber").
    private func shelfView(_ shelf: TickerFocusOrder.Shelf, width: CGFloat, spacing: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            title(shelf.section.title)
            chips(shelf.items, width: width)
        }
    }

    private func chips(_ news: [TickerItem], width: CGFloat) -> some View {
        let gap: CGFloat = 14
        let columns = min(4, max(1, floor((width + gap) / (270 + gap))))
        let chipWidth = (width + gap) / columns - gap
        return ScrollView(.horizontal) {
            LazyHStack(spacing: gap) {
                ForEach(news) { item in
                    TickerRadarRow(controller: controller, palette: palette, item: item, layout: .chip)
                        .frame(width: chipWidth)
                }
            }.scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Try the full headline first, then the longest whole words that fit in two lines.
struct TickerFocusHeadline: View {
    let title: String

    var body: some View {
        Text(title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).hidden()
            .overlay(alignment: .topLeading) {
                ViewThatFits(in: .vertical) {
                    Text(title).fixedSize(horizontal: false, vertical: true)
                    ForEach(title.indices.filter { title[$0].isWhitespace }.reversed(), id: \.self) { end in
                        Text(String(title[..<end]) + "…").fixedSize(horizontal: false, vertical: true)
                    }
                    Text("…")
                }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(title)
    }
}
