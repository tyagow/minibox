import AppKit
import MiniBoxCore
import SwiftUI

/// Crisp Brazilian Portuguese relative age formatter (`agora`, `há 18s`, `há 4m`, `há 2h`, `HH:mm`).
enum TickerRelativeAge {
    static func format(_ date: Date, now: Date = Date()) -> String {
        let delta = max(0, Int(now.timeIntervalSince(date)))
        if delta < 25 { return "agora" }
        if delta < 60 { return "há \(delta)s" }
        let minutes = delta / 60
        if minutes < 60 { return "há \(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "há \(hours)h" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}

/// Colors of the three places a message can have. The same in every view.
extension TickerPlacement {
    var color: Color {
        switch self {
        case .needsYou: RadarGlass.amber
        case .goodToKnow: RadarGlass.metric
        case .filtered: RadarGlass.filtered
        }
    }

    func label(_ count: Int) -> String {
        switch self {
        case .needsYou: count == 1 ? "1 precisa de você" : "\(count) precisam de você"
        case .goodToKnow: "\(count) para saber"
        case .filtered: count == 1 ? "1 filtrada" : "\(count) filtradas"
        }
    }
}

extension TickerHUDController {
    /// A question stays in the sender's words. News is told by the reading.
    func line(_ item: TickerItem) -> String {
        let title = engine.cleanLayer1Title(for: item, followsThread: false)
        if item.hasPendingInteraction || item.requestedByUser || reader.placement(item) == .filtered { return title }
        return reader.reading(for: item)?.sentence ?? title
    }

    /// What the sender answered to the user's last words, while the decision is still open.
    func news(_ item: TickerItem) -> String? {
        guard item.hasPendingInteraction, let thread = item.interaction?.threadMessages, thread.contains(where: { $0.role == .human }),
              let last = thread.last, last.role == .agent else { return nil }
        return item.source + " respondeu: " + TickerAILayerEngine.sanitizeHighlightText(last.text, maxLength: 160)
    }

    /// One click answers only a simple question that the reading understood and found complete.
    func quickActions(_ item: TickerItem) -> [TickerCardAction] {
        guard item.streamID == nil else { return [] }
        let draft = store.decisions.draft(for: item)
        guard let interaction = item.interaction, interaction.blocks.isEmpty, interaction.input == nil,
              (1...2).contains(interaction.actions.count),
              !interaction.actions.contains(where: { $0.requiresInput || $0.requiresConfirmation || TickerProtocolContract.isRisky($0) }),
              let reading = reader.reading(for: item), reading.missing.isEmpty, !reading.isPartial,
              !draft.hasUnconfirmedObserverDraft, draft.inputText.isEmpty,
              // Decisions sent as prose are answered in their sheet, never with one click on "Enviar dúvida".
              TickerPassiveDecisionAdapter.analyze(item) == nil else { return [] }
        return interaction.actions
    }
}

struct TickerPill: View {
    @Environment(\.miniboxIsGlassShell) private var isGlass
    @Environment(\.miniboxScale) private var metrics
    let title: String
    var isPrimary = false
    /// A calm ghost: `white 0.07` fill with ink text. Solid mint stays for the primary CTA of an open card.
    var isGhost = false
    let action: () -> Void

    var body: some View {
        let token = MiniBoxTheme.actionToken(for: .primaryMint)
        let solid = isPrimary && !isGhost
        Button(action: action) {
            Text(title).font(metrics.font(.callout).weight(.semibold)).lineLimit(1)
                .padding(.horizontal, metrics.space(12)).frame(minHeight: metrics.controlHeight(28))
                .foregroundStyle(solid ? token.foregroundColor : MiniBoxTheme.Obsidian.ink)
                .background(solid ? token.backgroundColor : isGlass ? .white.opacity(0.09) : .white.opacity(isGhost ? 0.07 : 0.1), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).fixedSize()
    }
}

struct TickerQuickAnswers: View {
    let controller: TickerHUDController
    let item: TickerItem
    /// Inside a calm list row every quick answer is a ghost secondary.
    var calm = false
    var glass: TickerRadarRow.Layout?
    /// The front card in a narrow window: two answers still share one row.
    var tight = false
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        if item.isAnswerablePendingInteraction {
            let actions = controller.quickActions(item)
            if let waiting = controller.choiceUndo.pending[item.id] {
                if glass == .wing { TickerWingSending(choice: waiting) } else {
                    TickerUndoChoiceBar(choice: waiting, large: glass == .front) { controller.choiceUndo.cancel(item.id) }
                }
            } else if actions.isEmpty {
                pill("Responder", primary: glass == nil) { controller.open(item) }
            } else {
                ForEach(actions) { action in
                    pill(action.label, primary: action.id == actions[0].id) { answer(action) }
                }
            }
        } else if glass == .front || glass == .wing {
            pill("Abrir", primary: true) { controller.open(item) }
        }
    }

    @ViewBuilder private func pill(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        if let glass {
            let token = MiniBoxTheme.actionToken(for: primary && glass != .wing ? .primaryMint : .secondary)
            let large = glass == .front
            let side = glass == .wing
            let label = Text(title).font(metrics.font(tight ? 17 : large ? 21 : 16, weight: .semibold))
                .foregroundStyle(token.foregroundColor).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, metrics.space(side ? 12 : tight ? 16 : 24))
                .frame(minWidth: metrics.space(tight ? 96 : large ? 185 : side ? 114 : 144),
                       minHeight: metrics.controlHeight(tight ? 44 : large ? 56 : side ? 40 : 44))
                .background {
                    Capsule().fill(primary && !side ? RadarGlass.pearl : RadarGlass.smoke)
                        .overlay(Capsule().strokeBorder(MiniBoxTheme.GlassShell.composerRim, lineWidth: 0.75))
                }.contentShape(Capsule())
            if side { label }
            else { Button(action: action) { label }.buttonStyle(.plain).help(title) }
        } else {
            TickerPill(title: title, isPrimary: primary, isGhost: calm, action: action)
        }
    }

    /// The click waits in its undo window ("Enviando “Sim”… Desfazer"); the same commit as before runs when it ends.
    private func answer(_ action: TickerCardAction) {
        let controller = controller, item = item
        let undo = controller.choiceUndo
        let choice = TickerPendingChoice(itemID: item.id, actionID: action.id, label: action.label, variantID: nil,
                                         variantLetter: nil, previousVariantID: nil, startedAt: undo.now(),
                                         duration: TickerChoiceUndo.window)
        undo.schedule(choice) {
            let store = controller.store
            let draft = store.decisions.draft(for: item)
            if case .committed = store.decisions.commit(draft, actionID: action.id, explicitClick: true, store: store) {
                controller.didRespond(to: item.id)
            } else { controller.open(item) }
        }
    }
}

/// A side card of the Foco only previews: an answer waiting in its undo window is one quiet line there.
/// Desfazer lives on the front card, where it can be clicked (a side card takes no clicks).
struct TickerWingSending: View {
    @Environment(\.miniboxScale) private var metrics
    let choice: TickerPendingChoice

    var body: some View {
        HStack(spacing: metrics.space(8)) {
            Image(systemName: choice.switchedVariant ? "hand.point.up.left.fill" : "paperplane.fill")
                .font(metrics.iconFont(12, weight: .semibold)).foregroundStyle(RadarGlass.amber)
            Text(choice.headline).font(metrics.font(15, weight: .semibold))
                .foregroundStyle(MiniBoxTheme.VetoGlass.primary).lineLimit(1).truncationMode(.middle)
        }
        .frame(minHeight: metrics.controlHeight(40))
        .accessibilityElement(children: .combine)
    }
}

/// One visual hierarchy for numbers in the feed and the full reading.
struct TickerMetricHighlights: View {
    @Environment(\.miniboxScale) private var metrics
    let facts: [MiniBoxReading.Fact]
    let compact: Bool

    var body: some View {
        let layout = compact
            ? AnyLayout(TickerCardActionFlowLayout(spacing: metrics.space(14), lineSpacing: metrics.space(10)))
            : AnyLayout(HStackLayout(spacing: metrics.space(16)))
        layout {
            ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                if !compact && index > 0 {
                    Rectangle().fill(RadarGlass.hairline).frame(width: 0.5, height: metrics.space(42))
                }
                VStack(alignment: .leading, spacing: metrics.space(3)) {
                    Text(fact.value).font(metrics.font(compact ? 17 : 25, weight: .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(RadarGlass.metric)
                    Text(fact.name).font(metrics.font(compact ? .caption : .callout)).foregroundStyle(RadarGlass.tertiary)
                }
                .frame(maxWidth: compact ? nil : .infinity, alignment: .leading)
            }
        }
    }
}

/// One message in the list, in a column or in the recap.
/// Columns and recap share one hairline between rows. Standalone rows stay clear at rest.
/// A fixed 14 pt gutter keeps every title on one edge: it holds the unread dot, and only `.needsYou` adds a 2 pt amber edge.
struct TickerRadarRow: View {
    @Environment(\.miniboxIsGlassShell) private var isGlass
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    let item: TickerItem
    /// Inside a group of one AI, its name would only repeat the heading.
    var hidesSource = false
    enum Layout: Equatable { case standard, compact, list(wide: Bool), front, wing, chip }
    var layout: Layout = .standard
    /// Only the glass extends behind the front card. Positive on the right, negative on the left.
    var wingOverlap: CGFloat = 0
    var readingSpace: Namespace.ID?
    /// The front card in a narrow window: smaller type, a title on up to 3 lines, every answer in view.
    var tight = false
    @State private var showingTools = false
    @State private var isHovered = false

    private var store: TickerStore { controller.store }
    private var reader: TickerReader { controller.reader }
    private var details: Set<TickerRadarDetail> { controller.layout.details }

    static let gutterWidth: CGFloat = 14
    static let unreadDot: CGFloat = 6
    /// Every Radar row card, standard, compact and filtered alike: one corner family.
    static let cornerRadius: CGFloat = MiniBoxTheme.Radius.card
    /// The space between two rows of the list, so cards never touch.
    static let rowGap: CGFloat = 8

    var body: some View {
        if layout == .standard && !filtered { standardRow } else { glassRow }
    }

    @ViewBuilder private var standardRow: some View {
        let place = reader.placement(item)
        let current = store.items.first { $0.id == item.id } ?? item
        let isOpen = controller.state.selectedItemID == item.id
        let isUnread = !current.isRead
        let showsDot = isUnread || controller.incomingDecisionID == item.id
        let shape = RoundedRectangle(cornerRadius: metrics.corner(Self.cornerRadius), style: .continuous)
        HStack(alignment: .top, spacing: 0) {
            gutter(showsDot: showsDot)
            VStack(alignment: .leading, spacing: metrics.space(5)) {
                headline(place, isOpen: isOpen)
                if isGlass || item.hasPendingInteraction || reader.reading(for: item) == nil { evidence }
                if isGlass, details.contains(.summary),
                   let facts = reader.digest(for: item)?.metrics, !facts.isEmpty {
                    TickerMetricHighlights(facts: facts, compact: true).padding(.vertical, metrics.space(6))
                }
                if isGlass, !isOpen, details.contains(.answers), item.isAnswerablePendingInteraction {
                    TickerCardActionFlowLayout(spacing: metrics.space(8)) {
                        TickerQuickAnswers(controller: controller, item: item, calm: true)
                    }
                }
                HStack(spacing: metrics.space(8)) {
                    if details.contains(.origin) || isUnread { origin(place, current, isUnread: isUnread) }
                    Spacer(minLength: 0)
                    if !isGlass, !isOpen, details.contains(.answers) { TickerQuickAnswers(controller: controller, item: item, calm: true) }
                    TickerCardSourceTools(controller: controller, item: item)
                        .opacity(isGlass && !showsTools ? 0 : 1)
                        .allowsHitTesting(!isGlass || showsTools).accessibilityHidden(isGlass && !showsTools)
                }
            }
        }
        .padding(.leading, metrics.space(4))
        .padding([.trailing, .vertical], metrics.space(isGlass ? MiniBoxTheme.GlassShell.inset : 10))
        .overlay(alignment: .leading) {
            if place == .needsYou {
                Capsule().fill(RadarGlass.amber).frame(width: 2)
                    .padding(.vertical, metrics.space(10)).accessibilityHidden(true)
            }
        }
        .background {
            if isGlass {
                Rectangle().fill(RadarGlass.row)
                if isOpen || isHovered { Rectangle().fill(palette.hover) }
                Rectangle().fill(palette.divider).frame(height: 0.5).frame(maxHeight: .infinity, alignment: .bottom)
            } else {
                shape.fill(isOpen ? palette.raised : isHovered ? palette.hover : Color.clear)
            }
        }
        // The archive icon floats over a space the title always reserves, so the title never reflows on hover.
        .overlay(alignment: .topTrailing) {
            Button { controller.archiveItem(item) } label: {
                Image(systemName: "archivebox").font(metrics.iconFont(13, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .miniBoxIconLabel(name: "Arquivar", shortcut: "E")
            .padding(.top, metrics.space(7)).padding(.trailing, metrics.space(6))
            .opacity(isHovered ? 1 : 0).allowsHitTesting(isHovered)
            .accessibilityHidden(!isHovered)
        }
        .contentShape(Rectangle())
        .onTapGesture { controller.open(item) }
        .accessibilityElement(children: .contain).accessibilityAction { controller.open(item) }
        .accessibilityActions {
            if isGlass {
                Button("Ferramentas da mensagem") { showingTools.toggle() }
            }
        }
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { isHovered = hovering }
        }
        .contextMenu { menu(current) }
    }

    /// Fixed-width gutter, so a read and an unread title start at the same x.
    private func gutter(showsDot: Bool) -> some View {
        ZStack(alignment: .top) {
            if showsDot {
                Circle().fill(RadarGlass.orange)
                    .frame(width: metrics.icon(Self.unreadDot), height: metrics.icon(Self.unreadDot))
                    .padding(.top, metrics.space(7))
                    .accessibilityLabel("Não lida")
            }
        }
        .frame(width: metrics.space(Self.gutterWidth), alignment: .top)
    }

    private func headline(_ place: TickerPlacement, isOpen: Bool) -> some View {
        let isStrong = place == .needsYou || place == .goodToKnow
        let line = controller.line(item).trimmingCharacters(in: .whitespacesAndNewlines)
        return Text(line.isEmpty ? item.text : line)
            .font(metrics.font(isGlass ? MiniBoxTheme.GlassShell.headline : 14,
                               weight: isStrong ? (isGlass ? .medium : .semibold) : .regular, design: controller.config.fontStyle.fontDesign))
            .foregroundStyle(isStrong || isOpen ? palette.primaryText : palette.secondaryText)
            .lineLimit(2).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, metrics.space(24))
    }

    @ViewBuilder private var evidence: some View {
        let reading = reader.reading(for: item)
        if let news = controller.news(item) {
            Text(news).font(metrics.font(13, weight: .medium)).foregroundStyle(RadarGlass.orange).lineLimit(3).lineSpacing(metrics.space(2))
        } else if details.contains(.summary), let sentence = reading?.sentence ?? reader.digest(for: item)?.sentence,
                  !sentence.isEmpty, sentence != controller.line(item) {
            Text(sentence).font(metrics.font(isGlass ? MiniBoxTheme.GlassShell.body : 13, weight: .regular)).foregroundStyle(palette.secondaryText)
                .lineLimit(2).lineSpacing(metrics.space(2))
        }
        if let gaps = reading?.missing, !gaps.isEmpty, details.contains(.missing) {
            Text("Falta: " + gaps.joined(separator: " · ")).font(metrics.font(.caption))
                .foregroundStyle(RadarGlass.amber).lineLimit(1)
        }
    }

    private func origin(_ place: TickerPlacement, _ current: TickerItem, isUnread: Bool) -> some View {
        HStack(spacing: metrics.space(5)) {
            if controller.layout.view == .list, !controller.browsing, !item.requestedByUser, controller.storyController.storyGroupingEnabled,
               let story = controller.storyController.story(for: item.id), story.events.count > 1 {
                Text(story.noiseFoldBadge ?? "×\(story.events.count)")
                    .padding(.horizontal, metrics.space(5)).background(palette.line, in: Capsule()).fixedSize()
                if story.pendingDecisionCount > 1 {
                    Text("\(story.pendingDecisionCount) decisões").fixedSize()
                }
            }
            if current.isPinned { Image(systemName: "pin.fill").accessibilityLabel("Fixada") }
            if showsOriginAlways {
                // A narrow card drops whole parts of "quem · de onde · quando", never half a word (W16X).
                let forms = TickerCardOrigin.originLine(for: current).variants
                ViewThatFits(in: .horizontal) {
                    ForEach(forms, id: \.self) { form in originLine(current, isUnread: isUnread, base: form).fixedSize() }
                    originLine(current, isUnread: isUnread, base: forms.last ?? "")
                }
            } else {
                originLine(current, isUnread: isUnread, base: (hidesSource ? "" : item.source + " · ") + TickerRelativeAge.format(item.updatedAt))
            }
        }
        .lineLimit(1)
        .font(metrics.font(layout == .front ? (tight ? 13 : 16) : layout == .standard ? 11 : 12))
        .foregroundStyle(layout == .standard ? palette.tertiaryText : RadarGlass.secondary)
    }

    /// The new state in words, in the metadata line and to VoiceOver (never a NOVO capsule).
    static let newWord = "· nova"

    /// "Codex · agora · nova · lendo…" as one run of text, so every "·" has the same space on both sides (W16Q).
    /// `base` is the Foco's "quem · de onde · quando" (W16X) or a Lista row's short "Codex · há 4m".
    private func originLine(_ current: TickerItem, isUnread: Bool, base: String) -> Text {
        var line = Text(verbatim: base)
        if isUnread {
            let nova = Text(verbatim: " " + Self.newWord).fontWeight(layout == .standard ? .medium : .semibold)
                .foregroundStyle(RadarGlass.orange)
            line = Text("\(line)\(nova)")
        }
        if reader.isReading(item) {
            line = Text("\(line)\(Text(verbatim: " · lendo…"))")
        } else if current.interaction?.response != nil, controller.inlineSends[item.id] != .sent {
            line = Text("\(line)\(Text(verbatim: " · " + TickerAILayerEngine.statusLabel(for: current)))")
        }
        return line
    }

    @ViewBuilder private func menu(_ current: TickerItem) -> some View {
        Button("Arquivar (E)") { controller.archiveItem(item) }
        Button(current.isRead ? "Marcar como não lida" : "Marcar como lida") { store.markRead(id: item.id, isRead: !current.isRead) }
        Button(current.isPinned ? "Desafixar" : "Fixar") { store.togglePin(id: item.id) }
        if filtered {
            Button("Mostrar", action: rescue)
            Button("Mostrar sempre desta fonte") { reader.setRule(.init(name: item.sourceName, mode: .all)) }
        }
        if reader.isRescued(item) { Button("Filtrar de novo") { reader.setRescued(false, item) } }
        Button("Copiar texto") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.text, forType: .string)
        }
        Divider()
        Button("Só de \(item.source)") { controller.changeFilters([.source(item.source)]) }
        Button("Só de #\(item.channel)") { controller.changeFilters([.channel(item.channel)]) }
    }
}

extension TickerRadarRow {
    private var front: Bool { layout == .front }
    private var wing: Bool { layout == .wing }
    private var filtered: Bool { reader.placement(item) == .filtered }
    private var decision: Bool { controller.listPlacement(item) == .needsYou }
    private var isList: Bool { if case .list = layout { true } else { false } }
    private var narrowList: Bool { layout == .list(wide: false) }
    /// Summary, numbers and gaps, all from the item and its reading. The Lista shows at most three numbers.
    private var content: TickerListRowContent {
        TickerListRowContent(title: cardTitle, news: controller.news(item), reading: reader.reading(for: item),
                             digest: reader.digest(for: item), showsSummary: details.contains(.summary),
                             showsMissing: details.contains(.missing))
    }
    private var facts: [MiniBoxReading.Fact] {
        if isList { return content.facts }
        return details.contains(.summary) ? reader.digest(for: item)?.metrics ?? [] : []
    }
    private var showsTools: Bool { !wing && (showingTools || (isHovered && (layout != .compact || filtered))) }
    private var current: TickerItem { store.items.first { $0.id == item.id } ?? item }
    private var compactRow: some View {
        let selected = controller.state.selectedItemID == item.id
        let shape = RoundedRectangle(cornerRadius: metrics.corner(Self.cornerRadius), style: .continuous)
        let title = controller.line(item)
        return HStack(alignment: .top, spacing: metrics.space(7)) {
            Circle().fill(decision ? RadarGlass.edge : reader.placement(item).color)
                .frame(width: 7, height: 7).padding(.top, metrics.space(6))
            VStack(alignment: .leading, spacing: metrics.space(4)) {
                Text(title).font(metrics.font(13, weight: selected ? .semibold : .medium))
                    .lineLimit(2).allowsTightening(true).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true).help(title)
                if filtered {
                    Text(reader.filterExplanation(item)).font(metrics.font(.caption)).foregroundStyle(RadarGlass.filtered)
                }
                Text(item.source + " · " + TickerRelativeAge.format(item.updatedAt))
                    .font(metrics.font(10.5)).foregroundStyle(selected ? RadarGlass.primary : RadarGlass.tertiary)
                    .lineLimit(1).minimumScaleFactor(0.72)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, metrics.space(9)).padding(.vertical, metrics.space(10))
        .background(.white.opacity(selected ? 0.13 : isHovered ? 0.05 : 0), in: shape)
        .overlay(shape.strokeBorder(selected ? RadarGlass.hairline : .clear, lineWidth: 0.5))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var glassRow: some View {
        let entry = current
        return Group {
            if layout == .compact { compactRow }
            else if filtered { filteredRow }
            else if decision || front || wing { card }
            else if layout == .chip { chip }
            else { brief }
        }
        .foregroundStyle(.white)
        .contentShape(Rectangle())
        .onTapGesture { controller.open(item) }
        .overlay(alignment: decision || front ? .topTrailing : .trailing) {
            HStack(spacing: 0) {
                if filtered {
                    TickerPill(title: "Mostrar", action: rescue)
                        .help("Mostrar esta mensagem na lista")
                }
                TickerCardSourceTools(controller: controller, item: item)
                MiniBoxBarButton(icon: "archivebox", "Arquivar", keycap: "E") { controller.archiveItem(item) }
            }
            .environment(\.miniBoxBarTooltipSide, .top)
            .padding(.horizontal, 4).background { MiniBoxGlassBackdrop(.popover, blurs: false).clipShape(Capsule()) }
            .overlay(Capsule().strokeBorder(RadarGlass.hairline, lineWidth: 0.5))
            .padding(.trailing, front ? 28 : 10).padding(.top, decision || front ? 5 : 0)
            .opacity(showsTools ? 1 : 0).allowsHitTesting(showsTools).disabled(!showsTools)
            .accessibilityHidden(!showsTools)
        }
        .focusable(!wing)
        .focusEffectDisabled()
        .onKeyPress(.return) { controller.open(item); return .handled }
        .onKeyPress(.space) { showingTools.toggle(); return .handled }
        .onKeyPress(.escape) {
            guard showingTools else { return .ignored }
            showingTools = false
            return .handled
        }
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.14), value: showsTools)
        .accessibilityElement(children: .contain)
        .accessibilityAction { controller.open(item) }
        .accessibilityHint("Pressione espaço para mostrar as ferramentas")
        .accessibilityAction(named: "Ferramentas da mensagem") { showingTools.toggle() }
        .accessibilityActions {
            if filtered { Button("Mostrar", action: rescue) }
        }
        .accessibilityAction(named: "Arquivar") { controller.archiveItem(item) }
        .contextMenu { menu(entry) }
    }

    private var card: some View {
        let wide = layout == .list(wide: true)
        let small = front && tight
        let shape = RoundedRectangle(cornerRadius: metrics.corner(small ? 26 : front ? 38 : wing ? 32 : 17), style: .continuous)
        let highlighted = isHovered || controller.state.selectedItemID == item.id
        return HStack(spacing: metrics.space(20)) {
            VStack(alignment: .leading, spacing: small ? 12 : front ? 18 : metrics.space(wing ? 14 : 4)) {
                // W16X: who sent it, from where and when, before the headline, on every Foco card.
                if front || wing { metadata.padding(.leading, metrics.space(small ? 4 : front ? 11 : 18)) }
                glassHeadline()
                summary
                if front && !decision {
                    singleMetric.padding(.leading, metrics.space(small ? 4 : 11))
                } else if !wing && !facts.isEmpty {
                    numbers.padding(.vertical, small ? 4 : front ? 11 : metrics.space(6))
                }
                // A narrow Lista row keeps its text together and wraps the answers under it.
                if !wide && !isList { answers }
                if !front && !wing { metadata.padding(.top, metrics.space(3)) }
                if !wide && isList { answers.padding(.leading, metrics.space(18)).padding(.top, metrics.space(6)) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if wide {
                answers.frame(maxWidth: metrics.space(430), alignment: .trailing)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.top, facts.isEmpty ? 0 : metrics.space(28))
            }
        }
        // A narrow Lista row gives its side padding to the text and the answers.
        .padding(.leading, small ? 22 : front ? 38 : metrics.space(wing ? 16 : narrowList ? 18 : 26) + max(0, wingOverlap))
        .padding(.trailing, small ? 20 : front ? 34 : metrics.space(wing ? 16 : narrowList ? 18 : 32) + max(0, -wingOverlap))
        .padding(.vertical, small ? 22 : front ? 32 : metrics.space(wing ? 26 : 12))
        .frame(minHeight: small ? 0 : front ? 432 : wing ? 366 : metrics.space(100))
        .background {
            shape.fill(RadarGlass.surface)
                .background(Color.black.opacity(front ? 0.1 : 0), in: shape)
                .shadow(color: .black.opacity(front ? 0.42 : 0.12), radius: front ? 22 : 6, y: front ? 14 : 3)
            if front || wing {
                shape.fill(LinearGradient(stops: [.init(color: .white.opacity(front ? 0.23 : 0.12), location: 0),
                                                   .init(color: .clear, location: 0.12),
                                                   .init(color: .clear, location: 0.84),
                                                   .init(color: RadarGlass.orange.opacity(0.12), location: 1)],
                                          startPoint: .top, endPoint: .bottom))
            }
            // A Lista card is flat glass (Mock A): no lighter band at the top, which read as a bevel (W16Q).
        }
        .overlay(alignment: .leading) {
            if front {
                let rim = LinearGradient(colors: [RadarGlass.orange, .white.opacity(0.7), .white.opacity(0.32)],
                                         startPoint: .leading, endPoint: .trailing)
                shape.strokeBorder(rim, lineWidth: 1.4)
                    .shadow(color: RadarGlass.orange.opacity(0.44), radius: 7)
                shape.fill(LinearGradient(colors: [RadarGlass.orange.opacity(0.50), .clear],
                                          startPoint: .leading, endPoint: UnitPoint(x: 0.035, y: 0.5)))
                    .allowsHitTesting(false)
            } else if !wing {
                Rectangle().fill(RadarGlass.edge).frame(width: 6)
                    .frame(maxWidth: .infinity, alignment: .leading).clipShape(shape)
            }
        }
        .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.specularRim, lineWidth: highlighted ? 1 : 0.5))
        .padding(.bottom, front || wing ? 0 : metrics.space(Self.rowGap))
    }

    private var cardTitle: String {
        // A row answered from the Lista keeps its question while it says it was sent.
        if front || wing || controller.inlineSends[item.id] == .sent {
            return controller.engine.cleanLayer1Title(for: item, followsThread: false)
        }
        return controller.line(item)
    }

    /// `oneLine` keeps a "Vale saber" sentence on one line; the row falls back to two lines when it does not fit.
    private func glassHeadline(oneLine: Bool = false) -> some View {
        let line = cardTitle
        let small = front && tight
        let size: CGFloat = small ? 23 : front ? 32 : wing ? 19 : layout == .chip ? 14 : decision ? 21 : 16
        let dot = metrics.icon(small ? 10 : front ? 15 : 8)
        let baseline = dot / 2 + size * metrics.text * 0.34
        return HStack(alignment: .firstTextBaseline, spacing: metrics.space(small ? 9 : front ? 14 : 10)) {
            Circle().fill(RadarGlass.edge).frame(width: dot, height: dot)
                .radarTransition(item.id, in: readingSpace)
                .alignmentGuide(.firstTextBaseline) { _ in baseline }
                .opacity(!current.isRead || controller.incomingDecisionID == item.id ? 1 : 0)
            let title = line.isEmpty ? item.text : line
            Group {
                if layout == .chip {
                    TickerFocusHeadline(title: title)
                } else {
                    // A narrow front card wraps the whole title onto up to 3 lines instead of cutting it.
                    Text(title).lineLimit(oneLine ? 1 : small ? 3 : front || wing ? 2 : nil).minimumScaleFactor(small ? 0.82 : 1)
                        .fixedSize(horizontal: oneLine, vertical: true)
                }
            }
            .font(metrics.font(size, weight: decision ? .bold : .semibold, design: controller.config.fontStyle.fontDesign))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var summary: some View {
        let content = content
        Group {
            if let sentence = content.summary {
                Text(sentence).font(metrics.font(front && tight ? 16 : front ? 21 : wing ? 16 : 15))
                    .foregroundStyle(RadarGlass.secondary).lineLimit(wing || (front && tight) ? 4 : front ? 3 : nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !content.missing.isEmpty {
                Text("Falta: " + content.missing.joined(separator: " · ")).foregroundStyle(RadarGlass.orange)
                    .font(metrics.font(front && tight ? 15 : front ? 18 : 14, weight: .medium)).lineLimit(2)
            }
        }.padding(.leading, metrics.space(front && tight ? 4 : front ? 11 : 18))
    }

    @ViewBuilder private var numbers: some View {
        // A narrow Lista row uses the even grid too, so a divider never hangs alone at the start of a line.
        if front && tight { tightNumbers }
        else if layout == .list(wide: false) { tightNumbers.padding(.leading, metrics.space(14)) }
        else { flowNumbers }
    }

    /// One row when every number fits, else two per row in even columns. A number never sits alone on a short last row.
    private var tightNumbers: some View {
        let shown = Array(facts.prefix(4))
        func cell(_ fact: MiniBoxReading.Fact) -> some View {
            VStack(alignment: .leading, spacing: 1) {
                Text(fact.value).font(metrics.font(22, weight: .bold)).foregroundStyle(RadarGlass.metric)
                    .monospacedDigit().minimumScaleFactor(0.8)
                Text(fact.name).font(metrics.font(14)).foregroundStyle(RadarGlass.secondary)
            }.lineLimit(1)
        }
        let rows = stride(from: 0, to: shown.count, by: 2).map { Array(shown[$0..<min($0 + 2, shown.count)]) }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                ForEach(Array(shown.enumerated()), id: \.offset) { index, fact in
                    if index > 0 { Rectangle().fill(.white.opacity(0.42)).frame(width: 0.7, height: metrics.space(38)) }
                    cell(fact).fixedSize()
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, fact in
                            cell(fact).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if row.count == 1 { Color.clear.frame(height: 1) }
                    }
                }
            }
        }
        .padding(.leading, metrics.space(4))
        .accessibilityElement(children: .combine)
    }

    private var flowNumbers: some View {
        TickerCardActionFlowLayout(spacing: front ? 34 : metrics.space(32)) {
            ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                HStack(spacing: front ? 34 : metrics.space(32)) {
                    if index > 0 {
                        Rectangle().fill(.white.opacity(0.42)).frame(width: 0.7, height: metrics.space(front ? 55 : 36))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(fact.value).font(metrics.font(front ? 30 : 20, weight: .bold)).foregroundStyle(RadarGlass.metric)
                        Text(fact.name).font(metrics.font(front ? 18 : 14)).foregroundStyle(RadarGlass.secondary)
                    }.lineLimit(1)
                }
            }
        }.padding(.leading, metrics.space(front ? 11 : 18))
    }

    @ViewBuilder private var answers: some View {
        if isList {
            if details.contains(.answers), controller.state.selectedItemID != item.id,
               item.isAnswerablePendingInteraction || controller.inlineSends[item.id] != nil {
                TickerListAnswerBar(controller: controller, item: item, trailing: layout == .list(wide: true))
            }
        } else if details.contains(.answers), front || wing || item.isAnswerablePendingInteraction, controller.state.selectedItemID != item.id {
            TickerCardActionFlowLayout(spacing: metrics.space(front && tight ? 12 : 16), lineSpacing: 10) {
                TickerQuickAnswers(controller: controller, item: item, glass: layout, tight: front && tight)
            }
        }
    }

    /// The Foco's cards always say where they came from (W16X); a Lista row follows the "Origem" detail.
    private var showsOriginAlways: Bool { front || wing || layout == .chip }

    @ViewBuilder private var metadata: some View {
        if showsOriginAlways || details.contains(.origin) || !current.isRead {
            origin(reader.placement(item), current, isUnread: !current.isRead)
                .padding(.leading, metrics.space(decision && !front ? 18 : 0))
        }
    }

    @ViewBuilder private var singleMetric: some View {
        if let fact = facts.first(where: { Self.isMeaningfulMetric($0.value, title: controller.line(item)) }) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(fact.value).font(metrics.font(front && tight ? 20 : front ? 25 : 17, weight: .semibold)).monospacedDigit().foregroundStyle(RadarGlass.metric)
                Text(fact.name).font(metrics.font(front && tight ? 14 : front ? 16 : 13)).foregroundStyle(RadarGlass.secondary)
            }.lineLimit(1).fixedSize(horizontal: !front, vertical: true)
        }
    }

    /// A number worth a glance: not an id or hash (letters mixed with digits), not a number the title already says.
    nonisolated static func isMeaningfulMetric(_ value: String, title: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.filter(\.isNumber).count
        guard digits > 0, trimmed.count <= 12 else { return false }
        let letters = trimmed.filter(\.isLetter).count
        if letters > 2, !trimmed.contains(" ") { return false }
        if trimmed.allSatisfy(\.isNumber) {
            let words = title.split { !$0.isNumber }
            if words.contains(Substring(trimmed)) { return false }
        }
        return true
    }

    private func rescue() { reader.setRescued(true, item) }

    private var filteredRow: some View {
        let reason = reader.filterExplanation(item)
        let title = HStack(spacing: metrics.space(9)) {
            if item.priority != .normal {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(RadarGlass.amber)
                    .accessibilityLabel("Marcada urgente pela fonte")
            }
            Text(controller.line(item)).font(metrics.font(16, weight: .medium))
                .foregroundStyle(RadarGlass.tertiary).lineLimit(1)
        }
        let explanation = Text(reason).font(metrics.font(13)).foregroundStyle(RadarGlass.filtered)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.space(20)) {
                title
                explanation.lineLimit(1)
                Spacer(minLength: metrics.space(20))
                origin(.filtered, current, isUnread: false)
            }
            VStack(alignment: .leading, spacing: metrics.space(5)) {
                title
                explanation.lineLimit(2)
                origin(.filtered, current, isUnread: false)
            }.padding(.vertical, metrics.space(9))
        }
        .padding(.horizontal, metrics.space(18))
        .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(46), alignment: .leading)
        .background(RadarGlass.row.opacity(0.7), in: RoundedRectangle(cornerRadius: metrics.corner(Self.cornerRadius), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(Self.cornerRadius), style: .continuous)
            .strokeBorder(MiniBoxTheme.GlassShell.specularRim, lineWidth: 0.5))
        .padding(.bottom, metrics.space(Self.rowGap))
        .help(reason)
    }

    /// A "Vale saber" row of the Lista: dot and sentence, at most one number that means something, and where it came from
    /// on the right, all on one line. When the line does not fit, the origin and the number go under the sentence.
    private var brief: some View {
        let selected = controller.state.selectedItemID == item.id
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: metrics.space(16)) {
                glassHeadline(oneLine: true).layoutPriority(1)
                Spacer(minLength: metrics.space(16))
                singleMetric
                metadata.fixedSize()
            }
            VStack(alignment: .leading, spacing: metrics.space(4)) {
                glassHeadline()
                HStack(alignment: .firstTextBaseline, spacing: metrics.space(12)) {
                    metadata
                    Spacer(minLength: 0)
                    singleMetric
                }.padding(.leading, metrics.space(18))
            }
        }
        .padding(.leading, metrics.space(16)).padding(.trailing, metrics.space(20))
        .padding(.vertical, metrics.space(10))
        .frame(minHeight: metrics.controlHeight(46))
        .background(Color.white.opacity(selected ? 0.10 : isHovered ? 0.05 : 0), in: shape)
        .overlay(alignment: .bottom) {
            Rectangle().fill(MiniBoxTheme.GlassShell.specularRim).frame(height: 0.5).padding(.horizontal, metrics.space(8))
        }
    }

    private var chip: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous)
        return VStack(alignment: .leading, spacing: 4) {
            glassHeadline()
            singleMetric.padding(.leading, metrics.space(18))
            Spacer(minLength: 0)
            metadata.padding(.leading, metrics.space(18))
        }
        .padding(14).frame(height: max(126, 112 * metrics.text))
        .background(RadarGlass.surface, in: shape)
        .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.composerRim, lineWidth: 0.5))
    }
}
