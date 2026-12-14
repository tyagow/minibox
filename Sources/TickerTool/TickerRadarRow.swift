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
        case .needsYou: MiniBoxTheme.signalAmber
        case .goodToKnow: Color(red: 0.49, green: 0.74, blue: 0.98)
        case .filtered: Color(red: 0.42, green: 0.46, blue: 0.54)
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
              !draft.hasUnconfirmedObserverDraft, draft.inputText.isEmpty else { return [] }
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
                .background(solid ? token.backgroundColor : isGlass ? MiniBoxTheme.GlassShell.selected : .white.opacity(isGhost ? 0.07 : 0.1), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).fixedSize()
    }
}

struct TickerQuickAnswers: View {
    let controller: TickerHUDController
    let item: TickerItem
    /// Inside a calm list row every quick answer is a ghost secondary.
    var calm = false

    var body: some View {
        if item.isAnswerablePendingInteraction {
            let actions = controller.quickActions(item)
            if actions.isEmpty {
                TickerPill(title: "Responder", isPrimary: true, isGhost: calm) { controller.open(item) }
            } else {
                ForEach(actions) { action in
                    TickerPill(title: action.label, isPrimary: action.id == actions[0].id, isGhost: calm) { answer(action) }
                }
            }
        }
    }

    private func answer(_ action: TickerCardAction) {
        let store = controller.store
        let draft = store.decisions.draft(for: item)
        if case .committed = store.decisions.commit(draft, actionID: action.id, explicitClick: true, store: store) {
            controller.didRespond(to: item.id)
        } else { controller.open(item) }
    }
}

/// One visual hierarchy for numbers in the feed and the full reading.
struct TickerMetricHighlights: View {
    @Environment(\.miniboxScale) private var metrics
    let facts: [MiniBoxReading.Fact]
    let compact: Bool

    var body: some View {
        TickerCardActionFlowLayout(spacing: metrics.space(compact ? 14 : 22), lineSpacing: metrics.space(10)) {
            ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                VStack(alignment: .leading, spacing: metrics.space(3)) {
                    Text(fact.value).font(metrics.font(compact ? 17 : 23, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(MiniBoxTheme.GlassShell.send)
                    Text(fact.name).font(metrics.font(compact ? .caption : .callout)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                }
            }
        }
    }
}

/// One message in the list, in a column or in the recap.
/// Calm executive row: clear at rest, a `white 0.05` wash on hover, a raised `#191D26` surface when open.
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
    @State private var isHovered = false

    private var store: TickerStore { controller.store }
    private var reader: TickerReader { controller.reader }
    private var details: Set<TickerRadarDetail> { controller.layout.details }

    static let gutterWidth: CGFloat = 14
    static let unreadDot: CGFloat = 6
    static let cornerRadius: CGFloat = 12

    var body: some View {
        let place = reader.placement(item)
        let current = store.items.first { $0.id == item.id } ?? item
        let isOpen = controller.state.selectedItemID == item.id
        let isUnread = !current.isRead && place != .filtered
        let showsDot = place != .filtered && (isUnread || controller.incomingDecisionID == item.id)
        let shape = RoundedRectangle(cornerRadius: metrics.corner(Self.cornerRadius), style: .continuous)
        HStack(alignment: .top, spacing: 0) {
            gutter(showsDot: showsDot)
            VStack(alignment: .leading, spacing: metrics.space(5)) {
                headline(place, isOpen: isOpen)
                if isGlass || item.hasPendingInteraction || reader.reading(for: item) == nil { evidence }
                if isGlass, place != .filtered, details.contains(.summary),
                   let facts = reader.digest(for: item)?.metrics, !facts.isEmpty {
                    TickerMetricHighlights(facts: facts, compact: true).padding(.vertical, metrics.space(6))
                }
                if isGlass, place != .filtered, !isOpen, details.contains(.answers), item.isAnswerablePendingInteraction {
                    TickerCardActionFlowLayout(spacing: metrics.space(8)) {
                        TickerQuickAnswers(controller: controller, item: item, calm: true)
                    }
                }
                if place == .filtered {
                    Text(reader.filterExplanation(item)).font(metrics.font(.caption))
                        .foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                    Button("Mostrar sempre desta fonte") { reader.setRule(.init(name: item.sourceName, mode: .all)) }
                        .font(metrics.font(.caption).weight(.semibold)).foregroundStyle(TickerTheme.radar)
                        .frame(minHeight: metrics.controlHeight(28))
                }
                HStack(spacing: metrics.space(8)) {
                    if details.contains(.origin) || place == .filtered || isUnread { origin(place, current, isUnread: isUnread) }
                    Spacer(minLength: 0)
                    if place == .filtered {
                        Button("Trazer de volta") { reader.setRescued(true, item) }.foregroundStyle(.mint).font(metrics.font(.caption))
                    } else if !isGlass, !isOpen, details.contains(.answers) { TickerQuickAnswers(controller: controller, item: item, calm: true) }
                    TickerCardSourceTools(controller: controller, item: item)
                }
            }
        }
        .padding(.leading, metrics.space(4))
        .padding([.trailing, .vertical], metrics.space(isGlass ? MiniBoxTheme.GlassShell.inset : 10))
        .overlay(alignment: .leading) {
            if place == .needsYou {
                Capsule().fill(MiniBoxTheme.signalAmber).frame(width: 2)
                    .padding(.vertical, metrics.space(10)).accessibilityHidden(true)
            }
        }
        .background {
            if isOpen {
                shape.fill(MiniBoxGlassAwareFill(solid: palette.raised, glass: MiniBoxTheme.GlassShell.selected))
                    .shadow(color: isGlass ? place.color.opacity(0.36) : .clear, radius: 18)
                    .overlay(shape.strokeBorder(LinearGradient(colors: [palette.specular, .clear], startPoint: .top, endPoint: .center),
                                                lineWidth: 0.75))
            } else {
                shape.fill(isGlass ? MiniBoxTheme.GlassShell.card : isHovered ? palette.hover : Color.clear)
                    .shadow(color: isGlass ? .black.opacity(0.28) : .clear, radius: 12, y: 6)
                    .shadow(color: isGlass && isHovered ? place.color.opacity(0.42) : .clear, radius: 15)
            }
        }
        .overlay { if isGlass { shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: isHovered ? 1.5 : 0.75) } }
        // The archive icon floats over a space the title always reserves, so the title never reflows on hover.
        .overlay(alignment: .topTrailing) {
            Button { controller.archiveItem(item) } label: {
                Image(systemName: "archivebox").font(.system(size: metrics.icon(13), weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Arquivar (E)").accessibilityLabel("Arquivar")
            .padding(.top, metrics.space(7)).padding(.trailing, metrics.space(6))
            .opacity(isHovered ? 1 : 0).allowsHitTesting(isHovered)
            .accessibilityHidden(!isHovered)
        }
        .contentShape(Rectangle())
        .onTapGesture { controller.open(item) }
        .accessibilityElement(children: .contain).accessibilityAction { controller.open(item) }
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { isHovered = hovering }
        }
        .contextMenu { menu(current) }
    }

    /// Fixed-width gutter, so a read and an unread title start at the same x.
    private func gutter(showsDot: Bool) -> some View {
        ZStack(alignment: .top) {
            if showsDot {
                Circle().fill(TickerTheme.radar)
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
            Text(news).font(metrics.font(13, weight: .medium)).foregroundStyle(TickerTheme.radar).lineLimit(3).lineSpacing(metrics.space(2))
        } else if details.contains(.summary), let sentence = reading?.sentence ?? reader.digest(for: item)?.sentence,
                  !sentence.isEmpty, sentence != controller.line(item) {
            Text(sentence).font(metrics.font(isGlass ? MiniBoxTheme.GlassShell.body : 13, weight: .regular)).foregroundStyle(palette.secondaryText)
                .lineLimit(2).lineSpacing(metrics.space(2))
        }
        if let gaps = reading?.missing, !gaps.isEmpty, details.contains(.missing) {
            Text("Falta: " + gaps.joined(separator: " · ")).font(metrics.font(.caption))
                .foregroundStyle(MiniBoxTheme.signalAmber).lineLimit(1)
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
            Text((hidesSource ? "" : item.source + " · ") + TickerRelativeAge.format(item.updatedAt))
            if isUnread { Text("· nova").fontWeight(.medium).foregroundStyle(TickerTheme.radar) }
            if reader.isReading(item) { Text("· lendo…") }
            else if current.interaction?.response != nil { Text("· " + TickerAILayerEngine.statusLabel(for: current)) }
        }
        .lineLimit(1)
        .font(metrics.font(.caption))
        .foregroundStyle(palette.tertiaryText)
    }

    @ViewBuilder private func menu(_ current: TickerItem) -> some View {
        Button("Arquivar (E)") { controller.archiveItem(item) }
        Button(current.isRead ? "Marcar como não lida" : "Marcar como lida") { store.markRead(id: item.id, isRead: !current.isRead) }
        Button(current.isPinned ? "Desafixar" : "Fixar") { store.togglePin(id: item.id) }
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
