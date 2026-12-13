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

    private var palette: TickerHUDPalette { .init(accent: controller.config.accentSwatch.color) }
    private var items: [TickerItem] { controller.frozenItems ?? controller.visibleItems }

    var body: some View {
        let waiting = items.filter { controller.reader.placement($0) == .needsYou }
        let incoming = controller.incomingDecision
        let lead = incoming.flatMap { $0.hasPendingInteraction ? $0 : nil } ?? waiting.first ?? incoming
        let answered = lead == nil ? controller.store.items.first { $0.id == controller.answeredID } : nil
        let unread = items.filter { !$0.isRead && controller.reader.placement($0) == .goodToKnow }.count
        let urgent = lead.map { controller.reader.placement($0) == .needsYou || controller.reader.reading(for: $0) == nil } == true
        let shape = Capsule(style: .continuous)

        HStack(spacing: metrics.space(6)) {
            if controller.archiveNoticeCount > 0 {
                HStack(spacing: metrics.space(8)) {
                    Image(systemName: "archivebox").foregroundStyle(palette.secondaryText)
                    Text(controller.archiveNoticeCount == 1 ? "Arquivado" : "\(controller.archiveNoticeCount) arquivadas")
                        .font(metrics.font(13, weight: .semibold))
                        .lineLimit(1)
                    Button("Desfazer") { _ = controller.undoArchive() }
                        .font(metrics.font(12, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.signalGreen)
                        .fixedSize()
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            } else {
                // Progressive ViewThatFits guarantees trailing icons (Clássico + ×) NEVER clip offscreen,
                // even with long quick-answer labels or when resizing down to 340pt at 1.44× XL.
                ViewThatFits(in: .horizontal) {
                    if let lead {
                        stripTier(lead: lead, answered: answered, waitingCount: waiting.count, unread: unread, urgent: urgent,
                                  showQuickAnswers: true, showNovo: true, showSource: true, showExtraCount: true)
                    }
                    stripTier(lead: lead, answered: answered, waitingCount: waiting.count, unread: unread, urgent: urgent,
                              showQuickAnswers: false, showNovo: true, showSource: true, showExtraCount: true)
                    stripTier(lead: lead, answered: answered, waitingCount: waiting.count, unread: unread, urgent: urgent,
                              showQuickAnswers: false, showNovo: false, showSource: true, showExtraCount: false)
                    stripTier(lead: lead, answered: answered, waitingCount: waiting.count, unread: unread, urgent: urgent,
                              showQuickAnswers: false, showNovo: false, showSource: false, showExtraCount: false)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
                .layoutPriority(1)
            }

            HStack(spacing: metrics.space(2)) {
                stripIcon("macwindow", "Usar modo Clássico") {
                    controller.setPresentationMode(.classic)
                }
                stripIcon("xmark", "Esconder") {
                    controller.hideHUD()
                }
            }
            .fixedSize()
            .layoutPriority(3)
        }
        .padding(.leading, metrics.space(14))
        .padding(.trailing, metrics.space(10))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.card, in: shape)
        .overlay(shape.strokeBorder(Color.white.opacity(isHovered ? 0.20 : 0.12), lineWidth: 1).allowsHitTesting(false))
        .fluidResizeHandles(
            edges: FluidResizeEdge.horizontalOnly,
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
        .environment(\.colorScheme, .dark)
        .buttonStyle(.plain)
        .miniBoxPinch(store: controller.config.displayScale)
        .miniBoxDisplay(store: controller.config.displayScale, editing: false, showsToast: true)
    }

    @ViewBuilder
    private func stripTier(
        lead: TickerItem?,
        answered: TickerItem?,
        waitingCount: Int,
        unread: Int,
        urgent: Bool,
        showQuickAnswers: Bool,
        showNovo: Bool,
        showSource: Bool,
        showExtraCount: Bool
    ) -> some View {
        let minHeadlineWidth: CGFloat = showQuickAnswers ? 120 : (showSource ? 96 : 0)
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
                        .fill(urgent ? TickerTheme.radar : MiniBoxTheme.signalGreen)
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
                        let isFresh = answered == nil && (!item.isRead || controller.incomingDecisionID == item.id)
                        if isFresh && showNovo {
                            Text("NOVO")
                                .font(metrics.font(9.5, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(urgent ? TickerTheme.radar : MiniBoxTheme.signalGreen)
                                .padding(.horizontal, metrics.space(6))
                                .padding(.vertical, metrics.space(2))
                                .background((urgent ? TickerTheme.radar : MiniBoxTheme.signalGreen).opacity(0.18), in: Capsule())
                                .fixedSize()
                        }
                        if showSource {
                            Text(item.source)
                                .font(metrics.font(12.5, weight: .semibold))
                                .foregroundStyle(palette.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .fixedSize(horizontal: true, vertical: false)
                                .frame(maxWidth: 120 * max(1.0, metrics.text), alignment: .leading)
                        }
                        Text(answered != nil ? TickerAILayerEngine.statusLabel(for: item) : controller.news(item) ?? controller.line(item))
                            .font(metrics.font(13, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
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
            .help(lead?.text ?? "Abrir o Radar")

            if showQuickAnswers, let lead {
                TickerQuickAnswers(controller: controller, item: lead)
                    .fixedSize()
            }
            if showExtraCount && waitingCount > 1 {
                Text("+\(waitingCount - 1)")
                    .font(metrics.font(11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, metrics.space(7))
                    .padding(.vertical, metrics.space(2.5))
                    .background(TickerTheme.radar.opacity(0.22), in: Capsule())
                    .fixedSize()
                    .help("Outras esperando você")
            }
        }
    }

    private func stripIcon(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        let side = min(metrics.controlHeight(28), 32)
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: min(metrics.icon(12.5), 15), weight: .semibold))
                .foregroundStyle(palette.secondaryText)
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .help(help)
        .accessibilityLabel(help)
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

    private var palette: TickerHUDPalette { .init(accent: controller.config.accentSwatch.color) }
    private var item: TickerItem? {
        (controller.frozenItems ?? controller.visibleItems).first { $0.id == itemID }
            ?? controller.store.items.first { $0.id == itemID }
    }

    private static let talkEnd = "fluid-talk-end"

    var body: some View {
        let radius = metrics.corner(16)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        VStack(spacing: 0) {
            header
            Rectangle().fill(palette.divider).frame(height: 0.75)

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
                                suppressDetachedLens: detachedLensKind,
                                calmAntiSlop: true,
                                onOriginalExpandedChange: onOriginalExpandedChange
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
                    .task(id: "\(controller.talkSize(item))") {
                        guard controller.talkSize(item) > 0 else { return }
                        try? await Task.sleep(for: .milliseconds(80))
                        guard !Task.isCancelled else { return }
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
                .background(palette.card)
                .overlay(alignment: .top) { Rectangle().fill(palette.divider).frame(height: 0.75) }
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
                .disabled(stale)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(isHovered ? 0.19 : 0.11), lineWidth: 1).allowsHitTesting(false))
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
        return HStack(spacing: metrics.space(8)) {
            Circle()
                .fill(item?.hasPendingInteraction == true ? TickerTheme.radar : MiniBoxTheme.signalGreen)
                .frame(width: metrics.icon(8), height: metrics.icon(8))
            if let item {
                Text(item.source + " · " + TickerRelativeAge.format(item.updatedAt))
                    .font(metrics.font(12, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
                if isRecent {
                    Text("NOVO")
                        .font(metrics.font(9.5, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(item.hasPendingInteraction ? TickerTheme.radar : MiniBoxTheme.signalGreen)
                        .padding(.horizontal, metrics.space(6))
                        .padding(.vertical, metrics.space(2))
                        .background((item.hasPendingInteraction ? TickerTheme.radar : MiniBoxTheme.signalGreen).opacity(0.16), in: Capsule())
                        .fixedSize()
                }
                if item.streamID != nil, item.isAnswerablePendingInteraction {
                    Text("Pede confirmação")
                        .font(metrics.font(10, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.signalGreen)
                        .padding(.horizontal, metrics.space(6))
                        .padding(.vertical, metrics.space(2))
                        .background(MiniBoxTheme.signalGreen.opacity(0.14), in: Capsule())
                }
            }
            Spacer(minLength: 0)
            if queue.count > 1, let idx = currentIndex {
                HStack(spacing: metrics.space(2)) {
                    headerIcon("chevron.left", "Card anterior (K)") {
                        controller.moveSelection(by: -1)
                    }
                    Text("\(idx + 1)/\(queue.count)")
                        .font(metrics.font(11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.tertiaryText)
                    headerIcon("chevron.right", "Próximo card (J)") {
                        controller.moveSelection(by: 1)
                    }
                }
            }
            if let item {
                Button {
                    TickerTheaterWindowController.shared.open(item: item, controller: controller)
                } label: {
                    HStack(spacing: metrics.space(4)) {
                        Image(systemName: "rectangle.expand.vertical")
                            .font(.system(size: metrics.icon(10.5), weight: .semibold))
                        Text("Teatro")
                            .font(metrics.font(11, weight: .semibold))
                    }
                    .foregroundStyle(MiniBoxTheme.signalGreen)
                    .padding(.horizontal, metrics.space(8))
                    .padding(.vertical, metrics.space(3.5))
                    .background(MiniBoxTheme.signalGreen.opacity(0.13), in: Capsule())
                }
                .help("Abrir em Teatro Adaptativo (⌘⇧T)")
            }
            headerIcon(
                isMaximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                isMaximized ? "Restaurar tamanho (⌘⇧F)" : "Maximizar card (⌘⇧F)",
                action: onToggleMaximize
            )
            if canDetachLens {
                Button(action: onToggleLens) {
                    HStack(spacing: metrics.space(4)) {
                        Image(systemName: detachedLensKind != nil ? "rectangle.inset.filled" : "rectangle.split.2x1")
                            .font(.system(size: metrics.icon(11), weight: .semibold))
                        Text(detachedLensKind != nil ? "Acoplar" : "Lente")
                            .font(metrics.font(11, weight: .semibold))
                    }
                    .foregroundStyle(detachedLensKind != nil ? MiniBoxTheme.signalGreen : palette.secondaryText)
                    .padding(.horizontal, metrics.space(8))
                    .padding(.vertical, metrics.space(3.5))
                    .background(Color.white.opacity(0.07), in: Capsule())
                }
                .help(detachedLensKind != nil ? "Trazer evidência para dentro do card" : "Destacar evidência em janela própria")
            }
            Button {
                controller.toggleKeepOpen(itemID)
            } label: {
                Image(systemName: kept ? "pin.fill" : "pin")
                    .font(.system(size: metrics.icon(12), weight: .semibold))
                    .foregroundStyle(kept ? MiniBoxTheme.signalGreen : palette.tertiaryText)
                    .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                    .contentShape(Rectangle())
            }
            .help(kept ? "Fixado: continua aberto após responder" : "Manter aberto após responder")
            .accessibilityLabel(kept ? "Desafixar card" : "Manter aberto após responder")
            if let item {
                headerIcon("archivebox", "Arquivar (E)") {
                    controller.archiveItem(item)
                }
            }
            headerIcon("xmark", "Recolher (Esc)", action: onClose)
        }
        .padding(.leading, metrics.space(18))
        .padding(.trailing, metrics.space(10))
        .frame(maxWidth: .infinity)
        .frame(height: metrics.controlHeight(38))
        .background(palette.card)
        .miniBoxWindowDragHandle()
    }

    private func headerIcon(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: metrics.icon(12.5), weight: .semibold))
                .foregroundStyle(palette.secondaryText)
                .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                .contentShape(Rectangle())
        }
        .help(help)
        .accessibilityLabel(help)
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
        let radius = metrics.corner(16)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        let isInteractiveStage = payload.kind == .visualMock || payload.kind == .localPrototype
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(palette.divider).frame(height: 0.75)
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
        .background(palette.card, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(isHovered ? 0.20 : 0.12), lineWidth: 1).allowsHitTesting(false))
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
        .environment(\.colorScheme, .dark)
        .buttonStyle(.plain)
        .miniBoxPinch(store: displayScale)
        .miniBoxDisplay(store: displayScale, editing: false, showsToast: false)
    }

    private var header: some View {
        HStack(spacing: metrics.space(7)) {
            Image(systemName: payload.kind.symbolName)
                .font(.system(size: metrics.icon(12.5), weight: .semibold))
                .foregroundStyle(MiniBoxTheme.signalGreen)
            Text(payload.kind.title)
                .font(metrics.font(12.5, weight: .semibold))
                .foregroundStyle(palette.primaryText)
            Text("· " + sourceLabel)
                .font(metrics.font(11.5, weight: .medium))
                .foregroundStyle(palette.tertiaryText)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let onOpenTheater {
                Button(action: onOpenTheater) {
                    HStack(spacing: metrics.space(4)) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: metrics.icon(10.5), weight: .semibold))
                        Text("Teatro")
                            .font(metrics.font(11, weight: .semibold))
                    }
                    .foregroundStyle(MiniBoxTheme.signalGreen)
                    .padding(.horizontal, metrics.space(7))
                    .padding(.vertical, metrics.space(3))
                    .background(MiniBoxTheme.signalGreen.opacity(0.14), in: Capsule())
                }
                .help("Expandir em Teatro Fullscreen")
            }
            if let controller,
               let itemID,
               let liveItem = controller.store.items.first(where: { $0.id == itemID }) {
                Button {
                    controller.archiveItem(liveItem)
                } label: {
                    Image(systemName: "archivebox")
                        .font(.system(size: metrics.icon(12), weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: metrics.controlHeight(26), height: metrics.controlHeight(26))
                        .background(Color.white.opacity(0.07), in: Circle())
                }
                .help("Arquivar card (E)")
                .accessibilityLabel("Arquivar card")
            }
            Button(action: onDockInline) {
                HStack(spacing: metrics.space(4)) {
                    Image(systemName: "arrow.down.left.and.arrow.up.right")
                        .font(.system(size: metrics.icon(10.5), weight: .semibold))
                    Text("Acoplar")
                        .font(metrics.font(11, weight: .semibold))
                }
                .foregroundStyle(palette.secondaryText)
                .padding(.horizontal, metrics.space(7))
                .padding(.vertical, metrics.space(3))
                .background(Color.white.opacity(0.07), in: Capsule())
            }
            .help("Voltar para dentro da leitura")
        }
        .padding(.horizontal, metrics.space(14))
        .frame(maxWidth: .infinity)
        .frame(height: metrics.controlHeight(36))
        .background(palette.canvas.opacity(0.65))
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
                    .background(palette.canvas, in: RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous)
                            .strokeBorder(palette.divider, lineWidth: 0.75)
                    )
            }
        }
    }

    private func metricTile(_ metric: TickerMetricCard) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(12), style: .continuous)
        return VStack(alignment: .leading, spacing: metrics.space(4)) {
            Text(metric.label.uppercased())
                .font(metrics.font(9.5, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(palette.tertiaryText)
                .lineLimit(1)
            Text(metric.value)
                .font(metrics.font(22, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(metric.tone.color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let delta = metric.delta, !delta.isEmpty {
                Text(delta)
                    .font(metrics.font(11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, metrics.space(12))
        .padding(.vertical, metrics.space(10))
        .background(palette.canvas, in: shape)
        .overlay(shape.strokeBorder(palette.divider, lineWidth: 0.75))
    }
}
