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
        return item.hasPendingInteraction ? title : reader.reading(for: item)?.sentence ?? title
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
    @Environment(\.miniboxScale) private var metrics
    let title: String
    var isPrimary = false
    let action: () -> Void

    var body: some View {
        let token = MiniBoxTheme.actionToken(for: .primaryMint)
        Button(action: action) {
            Text(title).font(metrics.font(.callout).weight(.semibold)).lineLimit(1)
                .padding(.horizontal, metrics.space(12)).frame(minHeight: metrics.controlHeight(28))
                .foregroundStyle(isPrimary ? token.foregroundColor : .white.opacity(0.93))
                .background(isPrimary ? token.backgroundColor : .white.opacity(0.1), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).fixedSize()
    }
}

struct TickerQuickAnswers: View {
    let controller: TickerHUDController
    let item: TickerItem

    var body: some View {
        if item.isAnswerablePendingInteraction {
            let actions = controller.quickActions(item)
            if actions.isEmpty {
                TickerPill(title: "Responder", isPrimary: true) { controller.open(item) }
            } else {
                ForEach(actions) { action in
                    TickerPill(title: action.label, isPrimary: action.id == actions[0].id) { answer(action) }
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

/// One message in the list, in a column or in the recap.
struct TickerRadarRow: View {
    @Environment(\.miniboxScale) private var metrics
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    let item: TickerItem
    /// Inside a group of one AI, its name would only repeat the heading.
    var hidesSource = false
    @State private var isHovered = false

    private var store: TickerStore { controller.store }
    private var reader: TickerReader { controller.reader }
    private var details: Set<TickerRadarDetail> { controller.layout.details }

    var body: some View {
        let place = reader.placement(item)
        let current = store.items.first { $0.id == item.id } ?? item
        let isOpen = controller.state.selectedItemID == item.id
        let isUnread = !current.isRead && place != .filtered
        let isJustArrived = controller.incomingDecisionID == item.id || isUnread
        let accentColor: Color = place == .needsYou ? place.color : MiniBoxTheme.signalGreen
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            headline(place, isRead: current.isRead, isOpen: isOpen, isJustArrived: isJustArrived, accentColor: accentColor)
            if item.hasPendingInteraction { evidence }
            HStack(spacing: metrics.space(8)) {
                if details.contains(.origin) || place == .filtered { origin(place, current, isUnread: isUnread) }
                Spacer(minLength: 0)
                if place == .filtered {
                    Button("Trazer de volta") { reader.setRescued(true, item) }.foregroundStyle(.mint).font(metrics.font(.caption))
                } else if !isOpen, details.contains(.answers) { TickerQuickAnswers(controller: controller, item: item) }
            }
        }
        .padding(metrics.space(11))
        .padding(.leading, (place == .needsYou || isUnread) ? metrics.space(4) : 0)
        .overlay(alignment: .leading) {
            if place == .needsYou || isUnread {
                Capsule()
                    .fill(accentColor)
                    .frame(width: 3)
                    .padding(.vertical, metrics.space(10))
            }
        }
        .background(
            isOpen
                ? Color.white.opacity(0.11)
                : (isUnread ? accentColor.opacity(isHovered ? 0.13 : 0.08) : Color.white.opacity(isHovered ? 0.05 : 0)),
            in: RoundedRectangle(cornerRadius: metrics.corner(11), style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: metrics.corner(11), style: .continuous)
                .strokeBorder(
                    isOpen
                        ? Color.white.opacity(0.18)
                        : (isUnread ? accentColor.opacity(0.28) : Color.clear),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        )
        .contentShape(Rectangle())
        .onTapGesture { controller.open(item) }
        .accessibilityElement(children: .contain).accessibilityAction { controller.open(item) }
        .onHover { isHovered = $0 }
        .contextMenu { menu(current) }
    }

    private func headline(_ place: TickerPlacement, isRead: Bool, isOpen: Bool, isJustArrived: Bool, accentColor: Color) -> some View {
        let isStrong = place == .needsYou || (!isRead && place != .filtered)
        return HStack(alignment: .top, spacing: metrics.space(7)) {
            if isJustArrived && place != .filtered {
                Circle()
                    .fill(accentColor)
                    .frame(width: metrics.icon(7.5), height: metrics.icon(7.5))
                    .padding(.top, metrics.space(5))
                    .accessibilityLabel("Não lida")
            }
            Text(controller.line(item))
                .font(metrics.font(14, weight: isStrong ? .semibold : .regular, design: controller.config.fontStyle.fontDesign))
                .foregroundStyle(isStrong || isOpen ? palette.primaryText : palette.secondaryText)
                .lineLimit(3).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            if isJustArrived && !isOpen && place != .filtered {
                Text("NOVO")
                    .font(metrics.font(9.5, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, metrics.space(6))
                    .padding(.vertical, metrics.space(2))
                    .background(accentColor.opacity(0.16), in: Capsule())
                    .fixedSize()
            }
            if isHovered {
                Button { controller.archiveItem(item) } label: {
                    Image(systemName: "archivebox").font(.system(size: metrics.icon(13), weight: .medium))
                        .foregroundStyle(palette.secondaryText).contentShape(Rectangle())
                }.help("Arquivar (E)").accessibilityLabel("Arquivar")
            }
        }
    }

    @ViewBuilder private var evidence: some View {
        let reading = reader.reading(for: item)
        if let news = controller.news(item) {
            Text(news).font(metrics.font(.callout).weight(.semibold)).foregroundStyle(TickerTheme.radar).lineLimit(3)
        } else if let reading, details.contains(.summary) {
            Text(reading.sentence).font(metrics.font(.callout)).foregroundStyle(palette.secondaryText).lineLimit(2)
        }
        if let gaps = reading?.missing, !gaps.isEmpty, details.contains(.missing) {
            Text("Falta: " + gaps.joined(separator: " · ")).font(metrics.font(.caption))
                .foregroundStyle(MiniBoxTheme.signalAmber).lineLimit(1)
        }
    }

    private func origin(_ place: TickerPlacement, _ current: TickerItem, isUnread: Bool) -> some View {
        HStack(spacing: metrics.space(5)) {
            if current.isPinned { Image(systemName: "pin.fill").accessibilityLabel("Fixada") }
            Text((hidesSource ? "" : item.source + " · ") + TickerRelativeAge.format(item.updatedAt))
            if place == .filtered, let reason = reader.reading(for: item)?.reason { Text("· " + reason) }
            else if reader.isReading(item) { Text("· lendo…") }
            else if current.interaction?.response != nil { Text("· " + TickerAILayerEngine.statusLabel(for: current)) }
        }
        .lineLimit(1)
        .font(metrics.font(.caption).weight(isUnread ? .medium : .regular))
        .foregroundStyle(isUnread ? palette.secondaryText : palette.tertiaryText)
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
