import MiniBoxCore
import SwiftUI

private struct RadarPanel: ViewModifier {
    @Environment(\.miniboxIsGlassShell) private var glass
    @Environment(\.miniboxScale) private var metrics
    var urgent: Bool

    func body(content: Content) -> some View {
        if glass {
            let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
            content.padding(metrics.space(18))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RadarGlass.surface, in: shape)
                .overlay(alignment: .leading) {
                    if urgent { Rectangle().fill(RadarGlass.edge).frame(width: 5) }
                }.clipShape(shape)
                .overlay(shape.strokeBorder(RadarGlass.hairline, lineWidth: 0.5))
        } else { content }
    }
}

extension View {
    @ViewBuilder func radarPane(_ enabled: Bool) -> some View {
        if enabled {
            let shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.floating, style: .continuous)
            background { MiniBoxGlassBackdrop(.window, blurs: false).clipShape(shape) }.clipShape(shape)
                .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.5).allowsHitTesting(false))
        } else { self }
    }

    @ViewBuilder func radarTransition(_ id: UUID, in space: Namespace.ID?) -> some View {
        if let space { matchedGeometryEffect(id: id, in: space, properties: .position) }
        else { self }
    }

    func radarPanel(urgent: Bool = false) -> some View { modifier(RadarPanel(urgent: urgent)) }
}

struct TickerRadarEmpty: View {
    @Environment(\.miniboxScale) private var metrics
    let title: String

    var body: some View {
        VStack(spacing: metrics.space(12)) {
            Image(systemName: "checkmark.circle").font(metrics.font(30)).foregroundStyle(RadarGlass.metric)
            Text(title).font(metrics.font(19, weight: .semibold)).foregroundStyle(RadarGlass.primary)
        }
        .shadow(color: .black.opacity(0.85), radius: 3, y: 1)
        .frame(maxWidth: .infinity, minHeight: metrics.space(160))
    }
}

// MARK: - Columns: who said what

struct TickerColumnsView: View {
    @Environment(\.miniboxScale) private var metrics
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    let items: [TickerItem]

    var body: some View {
        let groups = controller.groups(by: controller.columnGrouping, items)
        GeometryReader { proxy in
            let minimum = min(proxy.size.width, metrics.space(230) + (metrics.text - 1) * 120)
            let width = max(minimum, proxy.size.width / CGFloat(max(1, groups.count)))
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(groups) { group in
                        column(group).frame(width: width, height: proxy.size.height)
                            .overlay(alignment: .trailing) { Rectangle().fill(palette.divider).frame(width: 0.75) }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }

    private func column(_ group: TickerRadarGroup) -> some View {
        let reader = controller.reader
        let cut = controller.browsing ? [] : group.items.filter { reader.placement($0) == .filtered }
        let isCutColumn = controller.columnGrouping == .need && cut.count == group.items.count
        let rows = controller.browsing || isCutColumn ? group.items : group.items.filter { reader.placement($0) != .filtered }
        let waiting = group.items.filter { reader.placement($0) == .needsYou }.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: metrics.space(7)) {
                Circle().fill((waiting > 0 ? TickerPlacement.needsYou : isCutColumn ? .filtered : .goodToKnow).color)
                    .frame(width: metrics.icon(8), height: metrics.icon(8))
                Text(group.title).font(metrics.font(14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text(waiting > 0 ? "\(waiting) de \(group.items.count)" : "\(group.items.count)").monospacedDigit()
                    .foregroundStyle(waiting > 0 ? TickerPlacement.needsYou.color : palette.tertiaryText)
                    .help(waiting > 0 ? "\(waiting) esperam você, de \(group.items.count)" : "Mensagens")
            }
            .padding(.horizontal, metrics.space(14)).frame(height: metrics.controlHeight(46))
            .shadow(color: .black, radius: 3, y: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row($0) }
                    if !isCutColumn, !cut.isEmpty {
                        TickerFilteredSection(controller: controller, palette: palette, items: cut, compact: true)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous))
                .padding(.horizontal, metrics.space(6)).padding(.bottom, metrics.space(9))
            }
        }
    }

    private func row(_ item: TickerItem) -> some View {
        TickerRadarRow(controller: controller, palette: palette, item: item,
                       hidesSource: controller.columnGrouping == .agent).id(item.id)
    }
}

struct TickerSectionHeader: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let closed: Bool
    var filtered: [TickerItem] = []
    var compact = false
    let toggle: () -> Void

    var body: some View {
        let urgent = filtered.filter { $0.priority != .normal }.count
        Button {
            withAnimation(reduceMotion ? MiniBoxTheme.Motion.fade : MiniBoxTheme.Motion.settle, toggle)
        } label: {
            HStack(spacing: metrics.space(compact ? 7 : 14)) {
                if !compact { chevron }
                Text(title).font(metrics.font(compact ? 14 : 21, weight: .bold))
                if !filtered.isEmpty {
                    Text("\(filtered.count)").monospacedDigit().font(metrics.font(compact ? 12 : 15, weight: .semibold))
                        .foregroundStyle(RadarGlass.tertiary)
                    if urgent > 0 {
                        Label(compact ? "\(urgent)" : urgent == 1 ? "1 marcada urgente" : "\(urgent) marcadas urgentes",
                              systemImage: "exclamationmark.triangle")
                            .font(metrics.font(.caption)).foregroundStyle(RadarGlass.amber)
                            .accessibilityLabel("Marcadas como urgentes pela fonte: \(urgent)")
                    }
                }
                if compact { Spacer(minLength: 0); chevron }
            }
            .padding(.horizontal, compact ? metrics.space(9) : 0)
            .foregroundStyle(filtered.isEmpty ? RadarGlass.primary : RadarGlass.filtered)
            .shadow(color: .black.opacity(0.85), radius: 3, y: 1)
            .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(compact ? 40 : 60), alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(closed ? "Recolhida" : "Expandida")
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(metrics.font(compact ? 11 : 14, weight: .bold))
            .rotationEffect(.degrees(closed ? 0 : 90))
    }
}

struct TickerFilteredSection: View {
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    let items: [TickerItem]
    var compact = false
    var inSidebar = false

    var body: some View {
        TickerSectionHeader(title: "Filtradas", closed: !controller.showFiltered, filtered: items, compact: compact) {
            controller.showFiltered.toggle()
        }
        if controller.showFiltered {
            ForEach(items) { item in
                TickerRadarRow(controller: controller, palette: palette, item: item, layout: inSidebar ? .compact : .standard).id(item.id)
            }
        }
    }
}

// MARK: - Recap: what changed

struct TickerRecapView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    @State private var hovered: UUID?

    var body: some View {
        let recap = controller.recap
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.space(16)) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: metrics.space(8)) { heading(recap); Spacer(minLength: 0); periods }
                    VStack(alignment: .leading, spacing: metrics.space(8)) { heading(recap); periods }
                }.shadow(color: .black, radius: 3, y: 1)
                if recap.total > 0 {
                    TickerShareBar(counts: recap.counts, palette: palette).radarPanel()
                    lanes(recap)
                }
                ForEach(recap.lanes) { lane in
                    let told = lane.items.filter { controller.reader.placement($0) != .filtered }
                    if !told.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(lane.title).font(metrics.font(.callout).weight(.semibold)).foregroundStyle(palette.tertiaryText)
                                .padding(.leading, metrics.space(11)).padding(.bottom, metrics.space(8))
                                .shadow(color: .black, radius: 3, y: 1)
                            ForEach(told) { TickerRadarRow(controller: controller, palette: palette, item: $0, hidesSource: true) }
                        }
                    }
                }
            }
            .padding(metrics.space(18)).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func heading(_ recap: TickerRecap) -> some View {
        Text(recap.total == 0 ? "Nada mudou" : recap.total == 1 ? "1 mensagem" : "\(recap.total) mensagens")
            .font(metrics.font(24, weight: .bold)).fixedSize()
    }

    private var periods: some View {
        HStack(spacing: metrics.space(4)) {
            ForEach([15, 30, 60, 240], id: \.self) { minutes in
                let isOn = controller.layout.recapMinutes == minutes
                Button(minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h") { controller.layout.recapMinutes = minutes }
                    .buttonStyle(.plain)
                    .font(metrics.font(.callout).weight(.semibold)).fixedSize()
                    .foregroundStyle(isOn ? palette.primaryText : palette.tertiaryText)
                    .padding(.horizontal, metrics.space(8)).frame(minHeight: metrics.controlHeight(26))
                    .background(.white.opacity(isOn ? 0.12 : 0), in: Capsule()).contentShape(Capsule())
                    .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    /// One line per AI and one dot per message, so a quiet AI and a noisy one look different at once.
    private func lanes(_ recap: TickerRecap) -> some View {
        let nameWidth = metrics.space(110) + (metrics.text - 1) * 60
        let side = metrics.icon(11)
        return VStack(spacing: metrics.space(4)) {
            ForEach(recap.lanes) { lane in
                HStack(spacing: metrics.space(10)) {
                    Text(lane.title).font(metrics.font(.callout)).foregroundStyle(palette.secondaryText).lineLimit(1)
                        .frame(width: nameWidth, alignment: .leading)
                    GeometryReader { proxy in
                        Capsule().fill(palette.divider).frame(height: 1).frame(maxHeight: .infinity)
                        ForEach(recap.marks(lane, place: controller.reader.placement)) { mark in
                            dot(mark).position(x: side + mark.position * (proxy.size.width - side * 2), y: proxy.size.height / 2)
                        }
                    }
                }.frame(height: metrics.controlHeight(26))
            }
            HStack {
                Text(recap.start, style: .time)
                Spacer()
                Text("agora")
            }
            .font(metrics.font(.caption)).foregroundStyle(palette.tertiaryText).padding(.leading, nameWidth + metrics.space(10))
        }
        .radarPanel()
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: hovered)
    }

    private func dot(_ mark: TickerRecap.Mark) -> some View {
        let item = mark.items[0], count = mark.items.count
        let place = controller.reader.placement(item)
        let side = metrics.icon(count > 1 ? 18 : place == .filtered ? 7 : 11)
        let help = controller.line(item) + (count > 1 ? " (e mais \(count - 1))" : "")
        return Circle().fill(place.color).frame(width: side, height: side)
            .overlay {
                if count > 1 {
                    Text("\(count)").font(metrics.iconFont(10, weight: .bold)).monospacedDigit()
                        .foregroundStyle(MiniBoxTheme.Obsidian.darkInk)
                }
            }
            .scaleEffect(hovered == item.id && !reduceMotion ? 1.3 : 1)
            .frame(width: metrics.icon(22), height: metrics.controlHeight(26)).contentShape(Rectangle())
            .onHover { inside in hovered = inside ? item.id : hovered == item.id ? nil : hovered }
            .onTapGesture { controller.open(item) }
            .miniBoxIconLabel(name: help).accessibilityAddTraits(.isButton)
    }
}

/// How many messages needed the user, how many were news, and how many were cut.
struct TickerShareBar: View {
    @Environment(\.miniboxScale) private var metrics
    let counts: [TickerPlacement: Int]
    let palette: TickerHUDPalette

    var body: some View {
        let places = [TickerPlacement.needsYou, .goodToKnow, .filtered].filter { counts[$0, default: 0] > 0 }
        let total = max(1, counts.values.reduce(0, +))
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            GeometryReader { proxy in
                let free = proxy.size.width - CGFloat(places.count - 1) * 3
                HStack(spacing: 3) {
                    ForEach(places, id: \.self) { place in
                        Capsule().fill(place.color).frame(width: max(6, free * CGFloat(counts[place, default: 0]) / CGFloat(total)))
                    }
                }
            }.frame(height: metrics.icon(8)).clipped()
            HStack(spacing: metrics.space(14)) {
                ForEach(places, id: \.self) { place in
                    HStack(spacing: metrics.space(5)) {
                        Circle().fill(place.color).frame(width: metrics.icon(7), height: metrics.icon(7))
                        Text(place.label(counts[place, default: 0]))
                    }
                }
            }.font(metrics.font(.callout)).foregroundStyle(palette.secondaryText).lineLimit(1)
        }.accessibilityElement(children: .combine)
    }
}

// MARK: - Filter: what was cut, and why

struct TickerFilterView: View {
    @Environment(\.miniboxScale) private var metrics
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    let items: [TickerItem]

    var body: some View {
        let reader = controller.reader
        let counts = Dictionary(grouping: items, by: reader.placement).mapValues(\.count)
        let cut = controller.filteredItems(items)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(TickerHUDPresentation.filter.question).font(metrics.font(24, weight: .bold))
                    .padding(.bottom, metrics.space(16))
                TickerShareBar(counts: counts, palette: palette)
                    .radarPanel()
                if cut.isEmpty {
                    TickerRadarEmpty(title: TickerRadarChrome.emptyTitle(filtered: true))
                } else {
                    TickerFilteredSection(controller: controller, palette: palette, items: cut)
                }
            }
            .padding(metrics.space(24)).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Focus and Paths: one decision at a time

/// Position in the queue, the last receipt, and the way to the next decision.
struct TickerDecisionBar: View {
    @Environment(\.miniboxScale) private var metrics
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    let item: TickerItem

    var body: some View {
        let queue = controller.decisions
        let index = queue.firstIndex { $0.id == item.id } ?? 0
        let answered = controller.store.items.first { $0.id == controller.answeredID && $0.id != item.id }
        HStack(spacing: metrics.space(10)) {
            HStack(spacing: metrics.space(4)) {
                ForEach(queue.prefix(12)) { entry in
                    Capsule().fill(entry.id == item.id ? TickerPlacement.needsYou.color : .white.opacity(0.2))
                        .frame(width: entry.id == item.id ? metrics.icon(18) : metrics.icon(7), height: metrics.icon(7))
                }
            }.accessibilityHidden(true)
            Text("\(index + 1) de \(queue.count)").monospacedDigit().foregroundStyle(palette.secondaryText)
            if let answered, let interaction = answered.interaction {
                let eval = TickerDeliveryPhase.evaluate(state: interaction, sender: answered.source)
                let style = MiniBoxTheme.VetoGlass.deliveryToneStyle(for: eval.tone)
                HStack(spacing: metrics.space(5)) {
                    Image(systemName: eval.symbolName)
                        .font(metrics.iconFont(11, weight: .semibold))
                        .accessibilityHidden(true)
                    Text("\(answered.source): \(eval.shortLabel)").lineLimit(1)
                }
                .foregroundStyle(style.inkColor)
            }
            Spacer(minLength: 0)
            step("chevron.left", "Anterior", -1, isOn: index > 0)
            step("chevron.right", "Próxima", 1, isOn: index < queue.count - 1)
        }
        .font(metrics.font(.callout).weight(.medium))
        .shadow(color: .black, radius: 3, y: 1).padding(.horizontal, metrics.space(18)).frame(height: metrics.controlHeight(36))
    }

    private func step(_ symbol: String, _ title: String, _ offset: Int, isOn: Bool) -> some View {
        Button { controller.moveSelection(by: offset) } label: {
            Image(systemName: symbol).font(metrics.iconFont(13, weight: .semibold))
                .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.secondaryText).opacity(isOn ? 1 : 0.3).disabled(!isOn)
        .miniBoxIconLabel(name: title, shortcut: offset < 0 ? "K" : "J", side: .bottom)
    }
}

struct TickerPathsView: View {
    @Environment(\.miniboxScale) private var metrics
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    let item: TickerItem
    private let reader = TickerPathReader.shared

    init(controller: TickerHUDController, palette: TickerHUDPalette, item: TickerItem) {
        self.controller = controller
        self.palette = palette
        self.item = item
    }

    var body: some View {
        let path = reader.path(for: item)
        VStack(alignment: .leading, spacing: metrics.space(14)) {
            (Text(item.source + " · ") + Text(item.updatedAt, style: .time))
                .font(metrics.font(.caption)).foregroundStyle(palette.tertiaryText)
            Text(controller.line(item)).font(metrics.font(20, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            TickerDiagram(source: path.source, accent: TickerPlacement.needsYou.color).id(path.source)
            Text(note(path)).font(metrics.font(.caption)).foregroundStyle(palette.tertiaryText)
        }
        .foregroundStyle(palette.primaryText).radarPanel(urgent: true)
        .task(id: TickerReader.key(item)) { await reader.draw(item) }
    }

    private func note(_ path: TickerPathReader.Path) -> String {
        if reader.isDrawing(item) { return "Sua IA está desenhando o que cada opção muda…" }
        if !path.isFromSender { return "Desenhado pela sua IA só com o que está na mensagem. Clicar no desenho não responde." }
        return TickerPathReader.ownDiagram(item) == nil ? "A mensagem só traz as opções." : "Diagrama enviado por \(item.source). Clicar no desenho não responde."
    }
}

// MARK: - Customize

struct TickerRadarOptions: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var controller: TickerHUDController
    private let accent = RadarGlass.metric.opacity(0.68)

    var body: some View {
        let scale = controller.config.displayScale
        MiniBoxPopoverShell(size: .compact) {
            MiniBoxPopoverHeader(icon: "slider.horizontal.3", accent: RadarGlass.amber, title: "Personalizar",
                                 subtitle: controller.place == .floating ? "Só a janela flutuante" : "Só o Radar dentro do Veto")
            switch controller.layout.view {
            case .list: grouping("Separar a lista por", $controller.layout.listGrouping)
            case .columns: if controller.lens != .sources { grouping("Uma coluna para cada", $controller.layout.columnGrouping) }
            default: EmptyView()
            }
            MiniBoxPopoverSection(title: "Cada mensagem mostra") {
                ForEach(TickerRadarDetail.allCases, id: \.self) { detail in
                    HStack {
                        Text(detail.title)
                        Spacer(minLength: 0)
                        Toggle(detail.title, isOn: shows(detail)).toggleStyle(.miniBoxSwitch).controlSize(.small)
                    }
                }
            }
            MiniBoxPopoverSection(title: "Espaço, em todo o Veto") {
                HStack(spacing: metrics.space(6)) {
                    ForEach(MiniBoxVisualDensity.allCases, id: \.self) { density in
                        MiniBoxPopoverSegment(density.label, selected: scale.preference.density == density, accent: accent) {
                            scale.set(density: density)
                        }
                    }
                }
            }
            MiniBoxPopoverSection(title: "Texto, em todo o Veto") {
                HStack(spacing: metrics.space(6)) {
                    MiniBoxPopoverSegment("A −", selected: false, accent: accent) { scale.set(readingScale: scale.metrics.text - 0.1) }
                    Text("\(Int((scale.metrics.text * 100).rounded()))%").monospacedDigit().frame(minWidth: metrics.space(52))
                    MiniBoxPopoverSegment("A +", selected: false, accent: accent) { scale.set(readingScale: scale.metrics.text + 0.1) }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .tint(accent)
    }

    private func shows(_ detail: TickerRadarDetail) -> Binding<Bool> {
        Binding { controller.layout.details.contains(detail) } set: { isOn in
            if isOn { controller.layout.details.insert(detail) } else { controller.layout.details.remove(detail) }
        }
    }

    private func grouping(_ title: String, _ value: Binding<TickerRadarGrouping>) -> some View {
        MiniBoxPopoverSection(title: title) {
            HStack(spacing: metrics.space(6)) {
                ForEach(TickerRadarGrouping.allCases, id: \.self) { option in
                    MiniBoxPopoverSegment(option.title, selected: value.wrappedValue == option, accent: accent) { value.wrappedValue = option }
                }
            }
        }
    }
}
