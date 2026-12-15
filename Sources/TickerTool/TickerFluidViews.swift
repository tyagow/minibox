import AppKit
import MiniBoxCore
import SwiftUI

/// Concrete structured visual payload extracted from a `TickerItem` for the detached `Lente` silhouette.
/// Never synthesizes metrics or charts from prose — only real structured data qualifies.
enum TickerFluidLensPayload: Equatable {
    case visualMock(TickerParsedVisualMock)
    case localPrototype([MiniBoxLocalPrototypeLink])
    case metrics([TickerMetricCard])
    case chart(TickerChartSeries)
    case diagram(String)
    case codeDiff(title: String?, language: String?, snippet: String)

    var kind: FluidLensKind {
        switch self {
        case .visualMock: .visualMock
        case .localPrototype: .localPrototype
        case .metrics: .metrics
        case .chart: .chart
        case .diagram: .diagram
        case .codeDiff: .codeDiff
        }
    }

    static func extract(from item: TickerItem) -> TickerFluidLensPayload? {
        if let mock = item.visual?.visualMock, !mock.variants.isEmpty {
            return .visualMock(mock)
        }
        if let visual = item.visual {
            if let series = visual.series, !series.points.isEmpty {
                return .chart(series)
            }
            if let diagram = visual.diagramMermaid, !diagram.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .diagram(diagram)
            }
        }
        if let blocks = item.interaction?.blocks {
            for block in blocks {
                if case let .codeDiff(_, title, language, snippet) = block,
                   !snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return .codeDiff(title: title, language: language, snippet: snippet)
                }
            }
        }
        if item.isTrustedForLocalPrototype {
            let localLinks = MiniBoxLocalPrototypeDetector.extractLinks(
                urlString: item.urlString,
                details: item.details,
                fullContent: item.fullContent
            )
            if !localLinks.isEmpty {
                return .localPrototype(localLinks)
            }
        }
        if let visual = item.visual, !visual.metrics.isEmpty {
            return .metrics(visual.metrics)
        }
        return nil
    }
}

// MARK: - Shared Modo Livre chrome

/// One measure for the three Modo Livre surfaces (Faixa, Leitura, Lente): 40 pt header, 16 pt inset, the window glass radius.
enum TickerFluidChrome {
    static let headerHeight: CGFloat = 40
    static let horizontalInset: CGFloat = 16
    static let trailingInset: CGFloat = 10
    static let cornerRadius = MiniBoxWindowLayout.cornerRadius
}

// MARK: - 1. Faixa (Compact Ambient Pill)

/// Independent capsule anchor (`Faixa`) showing who is waiting or the 120s sent receipt without taking focus.
struct TickerFluidStripView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var controller: TickerHUDController
    var onResizeBegin: () -> Void = {}
    var onResize: (CGRect) -> Void = { _ in }
    var onResizeEnd: (CGRect) -> Void = { _ in }
    @State private var isHovered = false
    @State private var pulseTick = 0
    @State private var contentWidth: CGFloat = 0

    private var palette: TickerHUDPalette { .init(accent: controller.config.accentSwatch.color) }
    private var items: [TickerItem] { controller.frozenItems ?? controller.visibleItems }

    /// The narrowest slot that still shows a readable source name.
    static let minimumSlotWidth: CGFloat = 60

    /// Z0 spatial slots replace the single lead line once two or more messages are live and every slot keeps 60 pt.
    static func showsSpatialSlots(liveCount: Int, resolvedSlotWidth: CGFloat) -> Bool {
        liveCount >= 2 && resolvedSlotWidth >= minimumSlotWidth
    }

    var body: some View {
        Group {
            if controller.hasPendingDeliveryTicks {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    stripBody(now: context.date)
                }
            } else {
                stripBody(now: Date())
            }
        }
    }

    private func stripBody(now: Date) -> some View {
        let waiting = items.filter { controller.reader.placement($0) == .needsYou }
        let incoming = controller.incomingDecision
        let lead = incoming.flatMap { $0.hasPendingInteraction ? $0 : nil } ?? waiting.first ?? incoming
        let overdue = controller.overdueAnsweredItems(now: now)
        let firstOverdue = overdue.first
        let answered = (lead == nil && firstOverdue == nil) ? controller.store.items.first { $0.id == controller.answeredID } : nil
        let answeredEvaluation = answered.flatMap { controller.barDeliveryEvaluation(for: $0, now: now) }
        let unread = items.filter { !$0.isRead && controller.reader.placement($0) == .goodToKnow }.count
        let urgent = lead.map { controller.reader.placement($0) == .needsYou || controller.reader.reading(for: $0) == nil } == true
        return HStack(spacing: metrics.space(6)) {
            if controller.archiveNoticeCount > 0 {
                HStack(spacing: metrics.space(8)) {
                    Image(systemName: "archivebox").foregroundStyle(palette.secondaryText)
                    Text(controller.archiveNoticeCount == 1 ? "Arquivado" : "\(controller.archiveNoticeCount) arquivadas")
                        .font(metrics.font(13, weight: .semibold))
                        .lineLimit(1)
                    MiniBoxBarButton(icon: "arrow.uturn.backward", "Desfazer arquivamento", keycap: "⌘Z") {
                        _ = controller.undoArchive()
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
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
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            } else if let slots = spatialSlotsLayout(lead: lead) {
                slots
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .background(widthReader)
                    .clipped()
                    .layoutPriority(1)
            } else {
                // Progressive ViewThatFits guarantees trailing icons (Clássico + ×) NEVER clip offscreen,
                // even with long quick-answer labels or when resizing down to 340pt at 1.44× XL.
                ViewThatFits(in: .horizontal) {
                    if let lead {
                        stripTier(lead: lead, answered: answered, answeredEvaluation: answeredEvaluation,
                                  waitingCount: waiting.count, unread: unread, urgent: urgent,
                                  showQuickAnswers: true, showSource: true, showExtraCount: true)
                    }
                    stripTier(lead: lead, answered: answered, answeredEvaluation: answeredEvaluation,
                              waitingCount: waiting.count, unread: unread, urgent: urgent,
                              showQuickAnswers: false, showSource: true, showExtraCount: true)
                    stripTier(lead: lead, answered: answered, answeredEvaluation: answeredEvaluation,
                              waitingCount: waiting.count, unread: unread, urgent: urgent,
                              showQuickAnswers: false, showSource: true, showExtraCount: false)
                    stripTier(lead: lead, answered: answered, answeredEvaluation: answeredEvaluation,
                              waitingCount: waiting.count, unread: unread, urgent: urgent,
                              showQuickAnswers: false, showSource: false, showExtraCount: false)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .background(widthReader)
                .clipped()
                .layoutPriority(1)
            }

            if controller.archiveNoticeCount == 0,
               lead != nil,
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
                .layoutPriority(2)
            }

            HStack(spacing: metrics.space(2)) {
                TickerTheaterButton(controller: controller)
                MiniBoxBarButton(icon: "macwindow", "Usar modo Clássico") {
                    controller.setPresentationMode(.classic)
                }
                MiniBoxBarButton(icon: "xmark", "Esconder o Radar") {
                    controller.hideHUD()
                }
            }
            .fixedSize()
            .layoutPriority(3)
        }
        .padding(.leading, metrics.space(TickerFluidChrome.horizontalInset))
        .padding(.trailing, metrics.space(TickerFluidChrome.trailingInset))
        // A calm 40 pt pill, centered in its panel (the panel keeps its own height and resize limits).
        .frame(maxWidth: .infinity)
        .frame(height: metrics.controlHeight(TickerFluidChrome.headerHeight))
        // The Faixa is a pill of the one window glass.
        .miniBoxWindowShell()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fluidResizeHandles(
            edges: FluidResizeEdge.allEdgesAndCorners,
            minSize: FluidSpatialLayout.minSize(for: .strip),
            maxSize: CGSize(width: 860, height: 64),
            showCornerGrip: false,
            onBegin: onResizeBegin,
            onResize: onResize,
            onEnd: onResizeEnd
        )
        .miniBoxWindowDragHandle()
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.1)) {
                isHovered = hovering
            }
        }
        .onChange(of: controller.incomingDecisionID) { _, _ in pulseTick += 1 }
        .onChange(of: controller.visibleItems, initial: true) { _, live in
            controller.handsFree.reconcileFaixaSlots(items: live, reader: controller.reader)
        }
        .tickerTheaterShortcut(controller)
        .environment(\.colorScheme, .dark)
        .buttonStyle(.plain)
        .miniBoxPinch(store: controller.config.displayScale)
        .miniBoxDisplay(store: controller.config.displayScale, editing: false, showsToast: true)
    }

    @ViewBuilder
    private func stripTier(
        lead: TickerItem?,
        answered: TickerItem?,
        answeredEvaluation: TickerDeliveryPhase.Evaluation?,
        waitingCount: Int,
        unread: Int,
        urgent: Bool,
        showQuickAnswers: Bool,
        showSource: Bool,
        showExtraCount: Bool
    ) -> some View {
        let minHeadlineWidth: CGFloat = showQuickAnswers ? 120 : (showSource ? 96 : 0)
        let dotColor: Color = {
            if urgent { return TickerTheme.radar }
            if let answeredEvaluation {
                return MiniBoxTheme.VetoGlass.deliveryToneStyle(for: answeredEvaluation.tone).dotColor
            }
            return MiniBoxTheme.signalGreen
        }()
        let headlineColor: Color = {
            guard let answeredEvaluation else { return palette.primaryText }
            switch answeredEvaluation.tone {
            case .attention, .failed:
                return MiniBoxTheme.VetoGlass.deliveryToneStyle(for: answeredEvaluation.tone).inkColor
            default:
                return palette.primaryText
            }
        }()
        HStack(spacing: metrics.space(7)) {
            Button {
                if let item = lead ?? answered {
                    controller.open(item)
                } else if let first = items.first {
                    controller.open(first)
                } else {
                    controller.setPresentationMode(.classic)
                }
            } label: {
                HStack(spacing: metrics.space(7)) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: metrics.icon(8.5), height: metrics.icon(8.5))
                        .overlay {
                            if urgent {
                                Circle()
                                    .stroke(TickerTheme.radar.opacity(0.45), lineWidth: 2)
                                    .frame(width: metrics.icon(13), height: metrics.icon(13))
                            }
                        }
                        .frame(width: metrics.icon(15), height: metrics.icon(15))
                    if let item = lead ?? answered {
                        if showSource {
                            Text(item.source)
                                .font(metrics.font(12.5, weight: .semibold))
                                .foregroundStyle(palette.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .fixedSize(horizontal: true, vertical: false)
                                .frame(maxWidth: 120 * max(1.0, metrics.text), alignment: .leading)
                        }
                        Text(answeredEvaluation?.shortLabel ?? controller.news(item) ?? controller.line(item))
                            .font(metrics.font(13, weight: .semibold))
                            .foregroundStyle(headlineColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(minWidth: minHeadlineWidth, alignment: .leading)
                    } else {
                        Text(unread == 0 ? "Tudo em dia" : "Tudo em dia · \(unread) para saber")
                            .font(metrics.font(13, weight: .medium))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .help(lead?.text ?? answered?.text ?? "Abrir o Radar")
            .accessibilityLabel(Self.accessibilityLabel(lead: lead, answered: answered, incomingID: controller.incomingDecisionID))

            if showQuickAnswers, let lead {
                TickerQuickAnswers(controller: controller, item: lead)
                    .fixedSize()
            }
            if showExtraCount && waitingCount > 1 {
                Text("+\(waitingCount - 1)")
                    .font(metrics.font(12, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(palette.tertiaryText)
                    .fixedSize()
                    .help("Outras esperando você")
                    .accessibilityLabel("Mais \(waitingCount - 1) esperando você")
            }
        }
    }

    /// Width the strip gives its content, measured so the slots shrink instead of widening the pill.
    private var widthReader: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { contentWidth = proxy.size.width }
                .onChange(of: proxy.size.width) { _, width in contentWidth = width }
        }
    }

    /// Calm Z0 spatial slots: every live message keeps its address, `+N` holds the rest, `⌘⇧A` reads the lead.
    /// Returns `nil` for one message or a strip too narrow for 60 pt slots, so the single-line tiers apply.
    private func spatialSlotsLayout(lead: TickerItem?) -> AnyView? {
        let handsFree = controller.handsFree
        let snapshot = handsFree.faixaSnapshot
        let visible = TickerFaixaSpatialSlotsView.visibleSlots(snapshot, trimTrailingEmpty: true)
        let live = visible.compactMap { $0 }.count + snapshot.overflowCount
        let width = contentWidth > 0 ? contentWidth : 532
        let reserved = (snapshot.overflowCount > 0 ? metrics.controlHeight(34) + metrics.space(6) : 0)
            + metrics.controlHeight(28) + metrics.space(6)
        let slotWidth = TickerFaixaSpatialSlotsView.resolvedSlotWidth(
            base: TickerFaixaSpatialSlotsView.compactSlotWidth, textScale: metrics.text, slotCount: visible.count,
            maxWidth: width, reservedWidth: reserved, spacing: metrics.space(5)
        )
        guard Self.showsSpatialSlots(liveCount: live, resolvedSlotWidth: slotWidth) else { return nil }
        let player = handsFree.whisperPlayer
        let slots = { (maxWidth: CGFloat?) in
            TickerFaixaSpatialSlotsView(
                snapshot: snapshot,
                itemsByID: handsFree.slotItemsByID,
                selectedItemID: controller.state.selectedItemID,
                whisperActiveItemID: player.activeItemID,
                isWhisperActive: player.isActive,
                maxWidth: maxWidth,
                embedded: true,
                onSelect: { controller.open($0) },
                onToggleWhisper: { controller.toggleAudioWhisper(for: $0) },
                onOverflowTap: {
                    if let id = snapshot.overflowItemIDs.first, let item = handsFree.slotItemsByID[id] {
                        controller.open(item)
                    }
                }
            )
        }
        return AnyView(
            ViewThatFits(in: .horizontal) {
                // Wide strip: natural slot width plus the lead's quick answers.
                if let lead, lead.hasPendingInteraction {
                    HStack(spacing: metrics.space(8)) {
                        slots(nil).fixedSize()
                        TickerQuickAnswers(controller: controller, item: lead).fixedSize()
                    }
                }
                slots(nil).fixedSize()
                slots(width)
            }
        )
    }

    /// The pill shows no "novo" badge; VoiceOver still hears that the message is new.
    static func accessibilityLabel(lead: TickerItem?, answered: TickerItem?, incomingID: UUID?) -> String {
        guard let item = lead ?? answered else { return "Abrir o Radar" }
        let isFresh = answered == nil && (!item.isRead || incomingID == item.id)
        return isFresh ? item.text + ", nova" : item.text
    }
}

// MARK: - 2. Leitura (Editorial Reading Sheet + Welded Decision Footer)

/// Independent reading sheet (`Leitura`) with welded `TickerDock` footer so remote confirmation never detaches from its evidence.
struct TickerFluidReadingView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var controller: TickerHUDController
    let itemID: UUID
    let detachedLensKind: FluidLensKind?
    let canDetachLens: Bool
    var isMaximized: Bool = false
    let onToggleLens: () -> Void
    var onToggleMaximize: () -> Void = {}
    let onClose: () -> Void
    var onDrawerExpandedChange: ((Bool) -> Void)? = nil
    var onOriginalExpandedChange: ((Bool) -> Void)? = nil
    var onResizeBegin: () -> Void = {}
    var onResize: (CGRect) -> Void = { _ in }
    var onResizeEnd: (CGRect) -> Void = { _ in }
    var onResetAutoSize: (() -> Void)? = nil

    @State private var isHovered = false
    @State private var appeared = false
    @State private var cardHeight: CGFloat = 0

    private var palette: TickerHUDPalette { .init(accent: controller.config.accentSwatch.color) }

    /// Below this card height the sentence playhead would squeeze the headline and the welded footer.
    static func isHeightConstrained(cardHeight: CGFloat, textScale: CGFloat) -> Bool {
        cardHeight > 0 && cardHeight < 400 * max(1.0, textScale)
    }
    private var item: TickerItem? {
        (controller.frozenItems ?? controller.visibleItems).first { $0.id == itemID }
            ?? controller.store.items.first { $0.id == itemID }
    }

    private static let talkEnd = "fluid-talk-end"

    var body: some View {

        VStack(spacing: 0) {
            header
                .zIndex(20)
            Rectangle().fill(palette.line).frame(height: 1)

            if let item {
                let draft = controller.store.decisions.draft(for: item)
                let stale = draft.isSuperseded && item.hasPendingInteraction
                if stale {
                    TickerPill(title: "A pergunta mudou · Recarregar", isPrimary: true) {
                        controller.reload(item)
                    }
                    .padding(metrics.space(10))
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: metrics.space(16)) {
                            TickerReadingView(
                                item: item,
                                controller: controller,
                                palette: palette,
                                scrollProxy: proxy,
                                suppressDetachedLens: detachedLensKind,
                                calmAntiSlop: true,
                                onOriginalExpandedChange: onOriginalExpandedChange,
                                isHeightConstrained: Self.isHeightConstrained(cardHeight: cardHeight, textScale: metrics.text)
                            )
                            TickerConversationView(controller: controller, palette: palette, item: item)
                                .padding(.bottom, metrics.space(4))
                                .id(Self.talkEnd)
                        }
                        .padding(.horizontal, metrics.space(22))
                        .padding(.vertical, metrics.space(16))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .mask {
                        VStack(spacing: 0) {
                            Rectangle()
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
                        }
                    }
                    .onChange(of: controller.talkSize(item)) { previous, current in
                        guard current > previous else { return }
                        proxy.scrollTo(Self.talkEnd, anchor: .bottom)
                    }
                }
                .disabled(stale)

                TickerDock(
                    controller: controller,
                    palette: palette,
                    item: item,
                    draft: draft,
                    progressiveHoverComposer: true,
                    onDrawerExpandedChange: onDrawerExpandedChange
                )
                .padding(.horizontal, metrics.space(22))
                .padding(.vertical, metrics.space(10))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MiniBoxGlassAwareFill(solid: palette.elevated, glass: RadarGlass.row))
                .overlay(alignment: .top) { Rectangle().fill(palette.specular).frame(height: 1) }
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
                .disabled(stale)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { cardHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { _, height in cardHeight = height }
            }
        }
        .miniBoxWindowShell()
        .fluidResizeHandles(
            edges: FluidResizeEdge.allEdgesAndCorners,
            minSize: FluidSpatialLayout.minSize(for: .reading),
            maxSize: CGSize(width: 3200, height: 1800),
            showCornerGrip: true,
            onBegin: onResizeBegin,
            onResize: onResize,
            onEnd: onResizeEnd,
            onDoubleClickReset: onResetAutoSize
        )
        .scaleEffect(appeared || reduceMotion ? 1.0 : 0.985)
        .opacity(appeared || reduceMotion ? 1.0 : 0.01)
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.easeOut(duration: 0.16)) { appeared = true }
            }
        }
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.1)) { isHovered = hovering }
        }
        .tickerTheaterShortcut(controller, itemID: itemID)
        .tickerEscapeOrder(controller, onlyItemID: itemID)
        .environment(\.colorScheme, .dark)
        .buttonStyle(.plain)
        .font(metrics.font(12, weight: .medium))
        .miniBoxPinch(store: controller.config.displayScale)
        .miniBoxDisplay(store: controller.config.displayScale, editing: controller.state.isUserEditing, showsToast: false)
    }

    private var header: some View {
        let kept = controller.isKeptOpen(itemID)
        let queue = controller.queue
        let currentIndex = queue.firstIndex { $0.id == itemID }
        let isRecent = item.map { Date().timeIntervalSince($0.updatedAt) < 180 } ?? false
        return HStack(spacing: metrics.space(4)) {
            Circle()
                .fill(item?.hasPendingInteraction == true ? TickerTheme.radar : MiniBoxTheme.signalGreen)
                .frame(width: metrics.icon(8), height: metrics.icon(8))
                .padding(.trailing, metrics.space(4))
            if let item {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: metrics.space(4)) {
                        Text(item.source + " · " + TickerRelativeAge.format(item.updatedAt))
                            .font(metrics.font(12.5, weight: .semibold))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                        if isRecent {
                            Text("· nova").font(metrics.font(12.5, weight: .medium)).foregroundStyle(TickerTheme.radar).fixedSize()
                        }
                        if item.streamID != nil, item.isAnswerablePendingInteraction {
                            Text("· pede confirmação").font(metrics.font(12.5, weight: .medium))
                                .foregroundStyle(MiniBoxTheme.signalGreen).lineLimit(1)
                        }
                    }
                    Text(item.source).lineLimit(1)
                        .font(metrics.font(12.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                }
                .layoutPriority(-1)
            }
            Spacer(minLength: 0)
            if queue.count > 1, let idx = currentIndex {
                fluidDivider
                HStack(spacing: metrics.space(2)) {
                    MiniBoxBarButton(icon: "chevron.left", "Mensagem anterior", keycap: "K") {
                        controller.moveSelection(by: -1)
                    }
                    Text("\(idx + 1)/\(queue.count)").lineLimit(1)
                        .font(metrics.font(11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.tertiaryText)
                    MiniBoxBarButton(icon: "chevron.right", "Próxima mensagem", keycap: "J") {
                        controller.moveSelection(by: 1)
                    }
                }
            }
            fluidDivider
            if let item {
                let whisperOn = controller.handsFree.whisperPlayer.isActive
                MiniBoxBarButton(icon: TickerWhisperChrome.symbol(isActive: whisperOn),
                                 TickerWhisperChrome.title(isActive: whisperOn),
                                 keycap: TickerWhisperChrome.keycap, color: TickerTheme.radar, isOn: whisperOn) {
                    controller.toggleAudioWhisper(for: item)
                }
                TickerTheaterButton(controller: controller, item: item)
            }
            MiniBoxBarButton(icon: isMaximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                             isMaximized ? "Restaurar tamanho" : "Maximizar", keycap: "⌘⇧F", action: onToggleMaximize)
            if canDetachLens {
                MiniBoxBarButton(icon: detachedLensKind != nil ? "rectangle.inset.filled" : "rectangle.split.2x1",
                                 detachedLensKind != nil ? "Acoplar lente ao card" : "Abrir lente em outra janela",
                                 color: MiniBoxTheme.signalGreen, isOn: detachedLensKind != nil, action: onToggleLens)
            }
            MiniBoxBarButton(icon: kept ? "pin.fill" : "pin", kept ? "Desafixar" : "Fixar após responder",
                             color: MiniBoxTheme.signalGreen, isOn: kept) {
                controller.toggleKeepOpen(itemID)
            }
            fluidDivider
            if let item {
                MiniBoxBarButton(icon: "archivebox", "Arquivar", keycap: "E") {
                    controller.archiveItem(item)
                }
            }
            MiniBoxBarButton(icon: "xmark", "Recolher", keycap: "Esc", action: onClose)
        }
        .padding(.leading, metrics.space(TickerFluidChrome.horizontalInset))
        .padding(.trailing, metrics.space(TickerFluidChrome.trailingInset))
        .frame(maxWidth: .infinity)
        .frame(height: metrics.controlHeight(TickerFluidChrome.headerHeight))
        .background(MiniBoxGlassAwareFill(solid: palette.elevated, glass: RadarGlass.row))
        .miniBoxWindowDragHandle()
    }

    private var fluidDivider: some View {
        Rectangle().fill(palette.line).frame(width: 1, height: metrics.space(16))
            .padding(.horizontal, metrics.space(4)).accessibilityHidden(true)
    }
}

// MARK: - 3. Lente (Adaptive Structured Visual Companion)

/// Independent companion panel (`Lente`) adapting its silhouette to real metrics, charts, diagrams, or code diffs.
struct TickerFluidLensView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let payload: TickerFluidLensPayload
    let sourceLabel: String
    let displayScale: MiniBoxDisplayScale
    let accent: Color
    let onDockInline: () -> Void
    var controller: TickerHUDController? = nil
    var itemID: UUID? = nil
    var onOpenTheater: (() -> Void)? = nil
    var onResizeBegin: () -> Void = {}
    var onResize: (CGRect) -> Void = { _ in }
    var onResizeEnd: (CGRect) -> Void = { _ in }

    @State private var isHovered = false
    @State private var appeared = false
    @State private var copied = false

    private var palette: TickerHUDPalette { .init(accent: accent) }

    var body: some View {

        let isInteractiveStage = payload.kind == .visualMock || payload.kind == .localPrototype
        VStack(alignment: .leading, spacing: 0) {
            header
                .zIndex(20)
            Rectangle().fill(palette.line).frame(height: 1)
            if isInteractiveStage {
                content
                    .padding(metrics.space(10))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    content
                        .padding(metrics.space(14))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .miniBoxWindowShell()
        .fluidResizeHandles(
            edges: FluidResizeEdge.allEdgesAndCorners,
            minSize: FluidSpatialLayout.minSize(for: .lens),
            maxSize: CGSize(width: 3200, height: 1800),
            showCornerGrip: true,
            onBegin: onResizeBegin,
            onResize: onResize,
            onEnd: onResizeEnd
        )
        .scaleEffect(appeared || reduceMotion ? 1.0 : 0.98)
        .opacity(appeared || reduceMotion ? 1.0 : 0.01)
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.easeOut(duration: 0.18)) { appeared = true }
            }
        }
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.1)) { isHovered = hovering }
        }
        .tickerTheaterShortcut(controller, itemID: itemID)
        .environment(\.colorScheme, .dark)
        .buttonStyle(.plain)
        .miniBoxPinch(store: displayScale)
        .miniBoxDisplay(store: displayScale, editing: false, showsToast: false)
    }

    private var header: some View {
        HStack(spacing: metrics.space(7)) {
            Image(systemName: payload.kind.symbolName)
                .font(metrics.iconFont(12.5, weight: .semibold))
                .foregroundStyle(MiniBoxTheme.signalGreen)
            Text(payload.kind.title).lineLimit(1)
                .font(metrics.font(12.5, weight: .semibold))
                .foregroundStyle(palette.primaryText)
            Text("· " + sourceLabel)
                .font(metrics.font(11.5, weight: .medium))
                .foregroundStyle(palette.tertiaryText)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let onOpenTheater {
                MiniBoxBarButton(TickerTheaterEntry.title, symbol: TickerTheaterEntry.symbol, keycap: TickerTheaterEntry.keycap,
                                 help: TickerTheaterEntry.hint, color: RadarGlass.amber, isIconOnly: true, action: onOpenTheater)
            }
            if let controller,
               let itemID,
               let liveItem = controller.store.items.first(where: { $0.id == itemID }) {
                MiniBoxBarButton(icon: "archivebox", "Arquivar", keycap: "E") {
                    controller.archiveItem(liveItem)
                }
            }
            MiniBoxBarButton(icon: "rectangle.inset.filled", "Acoplar lente ao card", action: onDockInline)
        }
        .padding(.leading, metrics.space(TickerFluidChrome.horizontalInset))
        .padding(.trailing, metrics.space(TickerFluidChrome.trailingInset))
        .frame(maxWidth: .infinity)
        .frame(height: metrics.controlHeight(TickerFluidChrome.headerHeight))
        .background(MiniBoxGlassAwareFill(solid: palette.elevated, glass: RadarGlass.row))
        .miniBoxWindowDragHandle()
    }

    @ViewBuilder
    private var content: some View {
        switch payload {
        case .visualMock(let parsed):
            if let controller,
               let itemID,
               let liveItem = controller.store.items.first(where: { $0.id == itemID }),
               let liveParsed = liveItem.visual?.visualMock,
               let mock = TickerReadingView.sandboxMock(from: liveParsed) {
                let draft = controller.store.decisions.draft(for: liveItem)
                let selectedBinding = Binding<String>(
                    get: { draft.selectedVisualVariantID ?? mock.variants.first?.id ?? "" },
                    set: { draft.selectedVisualVariantID = $0 }
                )
                MiniBoxVisualMockReviewView(
                    mock: mock,
                    selectedVariantID: selectedBinding,
                    pins: TickerReadingView.pinsBinding(for: draft, mock: mock),
                    isStageMode: true,
                    onToggleTheater: nil
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if controller == nil, let mock = TickerReadingView.sandboxMock(from: parsed) {
                MiniBoxVisualMockReviewView(
                    mock: mock,
                    selectedVariantID: .constant(mock.variants.first?.id ?? ""),
                    pins: .constant([]),
                    isStageMode: true,
                    onToggleTheater: nil
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("Este card foi arquivado ou atualizado.")
                    .font(metrics.font(.callout))
                    .foregroundStyle(palette.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

        case .localPrototype(let links):
            MiniBoxLocalPrototypeStageView(
                links: links,
                onOpenExternal: { NSWorkspace.shared.open($0) },
                onToggleTheater: nil
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .metrics(let cards):
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: metrics.space(8))], spacing: metrics.space(8)) {
                ForEach(Array(cards.enumerated()), id: \.offset) { _, metric in
                    metricTile(metric)
                }
            }
            .textSelection(.enabled)

        case .chart(let series):
            TickerVisualChartView(series: series, accent: MiniBoxTheme.signalGreen, height: 118, style: palette.visualStyle)

        case .diagram(let mermaid):
            TickerDiagram(source: mermaid, accent: MiniBoxTheme.signalGreen)

        case .codeDiff(let title, let language, let snippet):
            VStack(alignment: .leading, spacing: metrics.space(8)) {
                HStack {
                    Text(title ?? (language?.uppercased() ?? "Código"))
                        .font(metrics.font(11.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                    Spacer(minLength: 0)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(snippet, forType: .string)
                        copied = true
                    } label: {
                        Label(copied ? "Copiado" : "Copiar", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(metrics.font(11, weight: .semibold))
                            .foregroundStyle(copied ? MiniBoxTheme.signalGreen : palette.secondaryText)
                    }
                }
                Text(snippet)
                    .font(metrics.font(11.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(palette.primaryText)
                    .textSelection(.enabled)
                    .padding(metrics.space(10))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(MiniBoxGlassAwareFill(solid: palette.canvas, glass: RadarGlass.row), in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                            .strokeBorder(palette.divider, lineWidth: 0.75)
                    )
            }
        }
    }

    private func metricTile(_ metric: TickerMetricCard) -> some View {
        TickerKPITile(metric: metric, style: palette.visualStyle)
    }
}
