import MiniBoxCore
import SwiftUI

/// Keep the feed's order within each priority. Only an explicit choice overrides the lead.
struct TickerFocusOrder {
    let items: [TickerItem]
    let index: Int

    init(_ decisions: [TickerItem], selection: UUID?) {
        items = decisions.sorted {
            if $0.hasPendingInteraction != $1.hasPendingInteraction { return $0.hasPendingInteraction }
            return $0.priority.sortRank < $1.priority.sortRank
        }
        index = items.firstIndex { $0.id == selection } ?? 0
    }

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
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    let items: [TickerItem]

    var body: some View {
        let order = controller.focusOrder
        let news = items.filter { controller.reader.placement($0) == .goodToKnow }
        GeometryReader { proxy in
            let width = max(1, proxy.size.width - metrics.space(88))
            let compact = proxy.size.height < 620 * metrics.text
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 12 : 20) {
                    heading(order)
                    if order.items.isEmpty {
                        Text("Nenhuma decisão espera você").font(metrics.font(19, weight: .medium))
                            .frame(maxWidth: .infinity, minHeight: 120)
                    } else {
                        cards(order, width: width)
                            .id(reduceMotion ? order.item(at: 0)?.id : nil)
                            .transition(.opacity)
                            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.84),
                                       value: order.item(at: 0)?.id)
                    }
                    Spacer(minLength: 0)
                    if !news.isEmpty {
                        title("Vale saber")
                        chips(news, width: width)
                    }
                }
                .frame(width: width)
                .frame(minHeight: max(0, proxy.size.height - (compact ? 20 : 86)), alignment: .top)
                .padding(.top, compact ? 10 : 48)
                .padding(.bottom, compact ? 10 : 38)
                .padding(.leading, metrics.space(32))
                .padding(.trailing, metrics.space(56))
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(.white)
        .focusable().focusEffectDisabled().focused($navigating)
        .onChange(of: controller.commandOpen, initial: true) { _, open in navigating = !open }
        .onKeyPress(.leftArrow) { move(order, by: 1) }
        .onKeyPress(.rightArrow) { move(order, by: -1) }
    }

    private func move(_ order: TickerFocusOrder, by step: Int) -> KeyPress.Result {
        guard order.items.count > 1, !controller.commandOpen else { return .ignored }
        controller.focusPreviewID = order.item(at: step)?.id
        navigating = true
        return .handled
    }

    private func title(_ name: String) -> some View {
        Text(name).font(metrics.font(24, weight: .medium)).shadow(color: .black, radius: 4, y: 1)
    }

    private func heading(_ order: TickerFocusOrder) -> some View {
        HStack {
            title("Precisa de você")
            Spacer()
            if order.items.count > 1 {
                MiniBoxBarButton(icon: "chevron.left", "Decisão à esquerda") { _ = move(order, by: 1) }
                Text("\(order.index + 1) de \(order.items.count)").monospacedDigit()
                MiniBoxBarButton(icon: "chevron.right", "Decisão à direita") { _ = move(order, by: -1) }
            }
        }
    }

    private func cards(_ order: TickerFocusOrder, width: CGFloat) -> some View {
        let narrow = width < 820 * metrics.text
        let frontWidth = narrow ? width : min(width * 0.58, max(536 * metrics.text, width * 0.50))
        let wingWidth = (width - frontWidth) / 2 + metrics.space(18)
        let layers = narrow ? Array(order.layers.prefix(1)) : order.layers
        return ZStack {
            ForEach(layers) { item in
                let front = item.id == layers.first?.id
                let side: CGFloat = front ? 0 : item.id == order.item(at: 1)?.id ? -1 : 1
                let scale: CGFloat = front ? 1 : 0.86
                let card = TickerRadarRow(controller: controller, palette: palette, item: item, layout: front ? .front : .wing)
                    .frame(width: front ? frontWidth : wingWidth / scale)
                    .scaleEffect(scale)
                    .blur(radius: front ? 0 : 0.5)
                    .rotationEffect(.degrees(Double(-side * 1.6)))
                    .opacity(front ? 1 : 0.94)
                Group {
                    if front {
                        card
                    } else {
                        // A side card is one target. Its preview buttons must never answer a decision.
                        card.disabled(true).allowsHitTesting(false).accessibilityHidden(true).drawingGroup()
                            .overlay {
                                Button {
                                    controller.focusPreviewID = item.id
                                    navigating = true
                                } label: {
                                    Color.clear.contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).accessibilityLabel("Ver " + controller.line(item))
                            }
                    }
                }
                .offset(x: side * (width - wingWidth) / 2)
                .zIndex(front ? 1 : 0)
            }
        }
        .frame(width: width)
    }

    private func chips(_ news: [TickerItem], width: CGFloat) -> some View {
        let gap = metrics.space(18)
        let chipWidth = min(width, max(250 * metrics.text, (width - 3 * gap) / 4))
        return ScrollView(.horizontal) {
            LazyHStack(spacing: gap) {
                ForEach(news) { item in
                    TickerRadarRow(controller: controller, palette: palette, item: item, layout: .chip)
                        .frame(width: chipWidth)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .fixedSize(horizontal: false, vertical: true)
    }
}
