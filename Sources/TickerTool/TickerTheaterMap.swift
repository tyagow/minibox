import AppKit
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - The Radar's items beside the stage (W16L)

/// One row of "Itens do Radar" in the Teatro: what the item is and where it stands, in words.
struct TickerTheaterMapEntry: Identifiable, Equatable, Sendable {
    enum Group: Int, Sendable { case needsYou, goodToKnow }

    enum Status: Equatable, Sendable {
        case needsAnswer, sending, answered, report

        var label: String {
            switch self {
            case .needsAnswer: "precisa de resposta"
            case .sending: "enviando"
            case .answered: "respondido"
            case .report: "relatório"
            }
        }

        /// Coral asks, amber is on its way, mint is done, a report stays quiet. The words say it too.
        var color: Color {
            switch self {
            case .needsAnswer: MiniBoxTheme.PlaceAccent.radar.color
            case .sending: RadarGlass.amber
            case .answered: RadarGlass.metric
            case .report: RadarGlass.secondary
            }
        }
    }

    let id: UUID
    let title: String
    let source: String
    let group: Group
    let status: Status
}

/// The order, the status and the moves of "Itens do Radar". Pure, so the tests read it without a window.
@MainActor enum TickerTheaterMap {
    /// The toggle that shows the items in place of ROTEIRO is remembered (R06: minibox.ticker.*).
    static let openKey = "minibox.ticker.theater.itemsOpen"
    static let groupTitles: [TickerTheaterMapEntry.Group: String] = [.needsYou: "Precisa de você", .goodToKnow: "Vale saber"]
    /// The most dots the collapsed form shows; the rest are counted beside them.
    static let maxDots = 9

    static func isOpen(_ defaults: UserDefaults) -> Bool { defaults.bool(forKey: openKey) }
    static func setOpen(_ open: Bool, in defaults: UserDefaults) { defaults.set(open, forKey: openKey) }

    static func status(of item: TickerItem, waiting: Bool) -> TickerTheaterMapEntry.Status {
        if waiting { return .sending }
        if item.isAnswerablePendingInteraction { return .needsAnswer }
        if item.interaction?.effectiveStatus == .responded { return .answered }
        return .report
    }

    /// Every item the Radar shows, "Precisa de você" first, then "Vale saber", each in the Radar's own order.
    /// Filtered items stay out; the item on stage is always listed, so it can be highlighted.
    static func entries(_ items: [TickerItem], current: UUID?, waiting: Set<UUID>,
                        placement: (TickerItem) -> TickerPlacement, title: (TickerItem) -> String,
                        stage: TickerItem? = nil) -> [TickerTheaterMapEntry] {
        var list = items
        if let stage, stage.id == current, !list.contains(where: { $0.id == stage.id }) { list.append(stage) }
        var seen = Set<UUID>()
        let rows: [TickerTheaterMapEntry] = list.compactMap { item in
            guard seen.insert(item.id).inserted else { return nil }
            let place = placement(item)
            if place == .filtered, item.id != current { return nil }
            return TickerTheaterMapEntry(id: item.id, title: title(item), source: item.source,
                                         group: place == .needsYou ? .needsYou : .goodToKnow,
                                         status: status(of: item, waiting: waiting.contains(item.id)))
        }
        return rows.filter { $0.group == .needsYou } + rows.filter { $0.group == .goodToKnow }
    }

    /// The item `step` rows away (↓ = +1, ↑ = -1). Nil at either end: the stage stays put.
    static func neighbor(of id: UUID, step: Int, in entries: [TickerTheaterMapEntry]) -> UUID? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return entries.first?.id }
        let next = index + step
        return entries.indices.contains(next) ? entries[next].id : nil
    }

    /// "Próximo · 3 de 5 · de <agente>" for the row `id` of `entries` (W16Z, after OK).
    static func arrival(_ id: UUID, in entries: [TickerTheaterMapEntry], item: (UUID) -> TickerItem?) -> TickerArchiveHandoff? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
        let agent = item(id).flatMap { TickerCardOrigin.originLine(for: $0).who } ?? ""
        return .next(id: id, position: index + 1, total: entries.count, agent: agent)
    }

    /// Where the stage goes when its item leaves the Radar: the next row, else the previous one, else nowhere.
    static func successor(of id: UUID, in entries: [TickerTheaterMapEntry]) -> UUID? {
        neighbor(of: id, step: 1, in: entries) ?? neighbor(of: id, step: -1, in: entries)
    }

    /// The dots the collapsed form shows: a window of `maxDots` around the item on stage.
    static func dotWindow(_ entries: [TickerTheaterMapEntry], current: UUID?, limit: Int = maxDots) -> ArraySlice<TickerTheaterMapEntry> {
        guard entries.count > limit else { return entries[...] }
        let index = entries.firstIndex { $0.id == current } ?? 0
        let start = min(max(0, index - limit / 2), entries.count - limit)
        return entries[start..<(start + limit)]
    }
}

/// Which item the Teatro shows. Switching changes this one value: the window, its frame and its place stay.
@MainActor @Observable
final class TickerTheaterNavigator {
    private(set) var itemID: UUID
    /// Reports the user marked OK in this Teatro, with when, so the stage says it in words.
    private(set) var acknowledged: [UUID: Date] = [:]
    /// The item the last Arquivar of this Teatro removed, for ⌘Z.
    var lastArchived: UUID?
    /// The item the last OK of this Teatro marked as read, and whether it was unread before, for ⌘Z.
    var lastRead: (id: UUID, wasUnread: Bool)?
    @ObservationIgnored var onChange: (@MainActor (UUID) -> Void)?
    /// W16Z: what the stage says after Arquivar or OK, the same words as the Foco (W16X): "Próximo · 2 de 5 · de
    /// Agente Exemplo" for a moment on the item that arrived, or "Tudo lido" when nothing is left.
    private(set) var handoff: TickerArchiveHandoff?
    /// How long the "Próximo" label stays. Pictures hold it longer.
    @ObservationIgnored var handoffDuration: Double = TickerArchiveHandoff.labelDuration
    @ObservationIgnored private var handoffTask: Task<Void, Never>?

    init(itemID: UUID) { self.itemID = itemID }

    /// True after the last item left: the stage says "Tudo lido" in place of the archived item.
    var isAllRead: Bool { handoff == .allRead }

    /// Shows `handoff`; a "Próximo" label leaves by itself after `handoffDuration`.
    func note(_ handoff: TickerArchiveHandoff?) {
        handoffTask?.cancel()
        self.handoff = handoff
        guard case .next = handoff else { return }
        let duration = handoffDuration
        handoffTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self, case .next = self.handoff else { return }
            self.handoff = nil
        }
    }

    /// Undo or a switch by hand: the label no longer describes the stage.
    func clearHandoff() { note(nil) }

    func select(_ id: UUID) {
        guard id != itemID else { return }
        itemID = id
        // A label that names another item, or "Tudo lido", leaves when the user picks an item himself.
        if let handoff, handoff.arrivalID != id { clearHandoff() }
        onChange?(id)
    }

    /// ↑ / ↓ in the Teatro. Returns false at either end.
    @discardableResult
    func step(_ delta: Int, in entries: [TickerTheaterMapEntry]) -> Bool {
        guard let next = TickerTheaterMap.neighbor(of: itemID, step: delta, in: entries) else { return false }
        select(next)
        return true
    }

    func acknowledge(_ id: UUID, at date: Date = Date()) { acknowledged[id] = date }
    func unacknowledge(_ id: UUID) { acknowledged[id] = nil }
}

extension TickerHUDController {
    /// "Itens do Radar" for the Teatro, read from what this Radar shows.
    func theaterMap(current: UUID?) -> [TickerTheaterMapEntry] {
        let stage = current.flatMap { id in store.items.first { $0.id == id } ?? store.archivedItems.first { $0.id == id } }
        return TickerTheaterMap.entries(displayItems, current: current, waiting: Set(choiceUndo.pending.keys),
                                        placement: { reader.placement($0) },
                                        title: { engine.cleanLayer1Title(for: $0, followsThread: false) }, stage: stage)
    }

    /// OK on a report: the Radar's "Marcar como lida", then the next row takes the stage, as after Arquivar. The item
    /// stays on the Radar, read. On the last row the stage stays and says "OK · marcado como lido". ⌘Z undoes it.
    /// Returns the item the stage moved to, or nil when it stayed.
    @discardableResult
    func theaterOK(_ item: TickerItem, navigator: TickerTheaterNavigator) -> UUID? {
        let map = theaterMap(current: item.id)
        let next = TickerTheaterMap.neighbor(of: item.id, step: 1, in: map)
        let wasUnread = store.items.first(where: { $0.id == item.id })?.isRead == false
        if wasUnread { store.markRead(id: item.id) }
        reader.recordUsed(item)
        navigator.acknowledge(item.id)
        navigator.lastRead = (item.id, wasUnread)
        navigator.lastArchived = nil
        if let next {
            navigator.select(next)
            // W16Z: the same words as after Arquivar, so the change of item is seen.
            navigator.note(TickerTheaterMap.arrival(next, in: map) { [store] id in store.items.first { $0.id == id } })
        }
        return next
    }

    /// ⌘Z in the Teatro: undoes the last OK (the item is unread again, if it was, and takes the stage back),
    /// else the Radar's undo of the last archive.
    @discardableResult
    func theaterUndo(navigator: TickerTheaterNavigator) -> Bool {
        guard let read = navigator.lastRead else { return theaterUndoArchive(navigator: navigator) }
        navigator.lastRead = nil
        guard store.items.contains(where: { $0.id == read.id }) else { return theaterUndoArchive(navigator: navigator) }
        if read.wasUnread { store.markRead(id: read.id, isRead: false) }
        navigator.unacknowledge(read.id)
        navigator.select(read.id)
        navigator.clearHandoff()
        return true
    }

    /// Arquivar in the Teatro: the Radar's own archive (⌘Z brings it back), then the next item takes the stage with
    /// "Próximo · 2 de 5 · de <agente>" (W16Z, the Foco's words). Returns the item the stage moved to, or nil when
    /// nothing is left: then the stage says "Tudo lido" and stays, so ⌘Z can still bring the item back.
    @discardableResult
    func theaterArchive(_ item: TickerItem, navigator: TickerTheaterNavigator) -> UUID? {
        let before = theaterMap(current: item.id)
        let next = TickerTheaterMap.successor(of: item.id, in: before)
        archiveItem(item)
        navigator.lastArchived = item.id
        navigator.lastRead = nil
        let lookup: (UUID) -> TickerItem? = { [store] id in
            store.items.first { $0.id == id } ?? store.archivedItems.first { $0.id == id }
        }
        let after = next.map { theaterMap(current: $0) } ?? []
        let handoff = TickerArchiveHandoff.after(archiving: [item.id], before: before.compactMap { lookup($0.id) },
                                                 front: item.id, after: after.compactMap { lookup($0.id) })
        let target = handoff?.arrivalID ?? next
        if let target { navigator.select(target) }
        navigator.note(handoff)
        return target
    }

    /// ⌘Z in the Teatro: the Radar's undo of the last archive. The restored item takes the stage again.
    @discardableResult
    func theaterUndoArchive(navigator: TickerTheaterNavigator) -> Bool {
        guard undoArchive() else { return false }
        if let id = navigator.lastArchived, store.items.contains(where: { $0.id == id }) { navigator.select(id) }
        navigator.lastArchived = nil
        navigator.clearHandoff()
        return true
    }
}

/// The card's own one-click answers (not a reply box). In the Teatro they stay in the dock, where their click gets
/// the undo window; the private AI's decision dock never stands in for them.
@MainActor enum TickerTheaterDock {
    static func hasOwnAnswers(_ item: TickerItem) -> Bool {
        guard item.isAnswerablePendingInteraction, let actions = item.interaction?.actions else { return false }
        return actions.contains { !$0.requiresInput && TickerDecisionSession.Draft.replyAction(in: [$0]) == nil }
    }

    /// The cut card's one-line "Perguntar ao agente: “…”" shows only on a card that asks nothing now: no decision
    /// dock, no pending question of its own, and not already sent from this stage.
    static func suggestsFirstQuestion(_ item: TickerItem, decisionDock: Bool, alreadySent: Bool) -> Bool {
        !alreadySent && !decisionDock && !item.isAnswerablePendingInteraction
    }
}

/// When the Teatro offers OK and Arquivar: a card that asks nothing of the user now (a report, or a card already
/// answered), and no answer waits in its undo window.
@MainActor enum TickerTheaterReportActions {
    static func applies(to item: TickerItem, waiting: Bool) -> Bool {
        !item.isAnswerablePendingInteraction && !waiting
    }

    /// "OK, li" shows only while the private AI's decision dock has nothing unanswered: two kinds of action side by
    /// side read as one choice. Arquivar stays. Return is OK only while OK is on screen.
    static func showsOK(decisionsPending: Bool) -> Bool { !decisionsPending }
}

// MARK: - Views

/// "Itens do Radar": the list that takes ROTEIRO's place in the Teatro's column when the user opens it.
struct TickerTheaterMapList: View {
    @Environment(\.miniboxScale) private var metrics
    let entries: [TickerTheaterMapEntry]
    let currentID: UUID?
    let onSelect: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(2)) {
            Text("Itens do Radar · \(entries.count)")
                .font(metrics.font(.caption).weight(.semibold)).tracking(1.4).textCase(.uppercase)
                .foregroundStyle(RadarGlass.tertiary)
            Text("↑ ↓ trocam o item. Clique para abrir aqui.")
                .font(metrics.font(14, weight: .medium)).foregroundStyle(RadarGlass.secondary)
                .lineLimit(1).padding(.bottom, metrics.space(4))
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: metrics.space(2)) {
                        ForEach([TickerTheaterMapEntry.Group.needsYou, .goodToKnow], id: \.rawValue) { group in
                            let rows = entries.filter { $0.group == group }
                            if !rows.isEmpty {
                                Text("\(TickerTheaterMap.groupTitles[group] ?? "") · \(rows.count)")
                                    .font(metrics.font(13, weight: .semibold))
                                    .foregroundStyle(group == .needsYou ? MiniBoxTheme.PlaceAccent.radar.color : RadarGlass.secondary)
                                    .padding(.top, metrics.space(group == .needsYou ? 2 : 10)).padding(.bottom, metrics.space(2))
                                ForEach(rows) { entry in
                                    TickerTheaterMapRow(entry: entry, isCurrent: entry.id == currentID) { onSelect(entry.id) }
                                        .id(entry.id)
                                }
                            }
                        }
                    }
                }
                .onAppear { if let currentID { proxy.scrollTo(currentID, anchor: .center) } }
            }
        }
        .padding(metrics.space(18))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous)
            .fill(MiniBoxTheaterGlass.card))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous)
            .strokeBorder(MiniBoxTheaterGlass.rim, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Itens do Radar")
    }
}

private struct TickerTheaterMapRow: View {
    @Environment(\.miniboxScale) private var metrics
    let entry: TickerTheaterMapEntry
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
        Button(action: action) {
            HStack(alignment: .center, spacing: metrics.space(10)) {
                TickerTheaterMapDot(status: entry.status, isCurrent: isCurrent)
                VStack(alignment: .leading, spacing: metrics.space(2)) {
                    Text(entry.title).font(metrics.font(14.5, weight: isCurrent ? .semibold : .medium))
                        .foregroundStyle(RadarGlass.primary).lineLimit(2).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(entry.status.label) · \(entry.source)")
                        .font(metrics.font(.caption)).foregroundStyle(isCurrent ? RadarGlass.secondary : RadarGlass.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(6))
            .frame(minHeight: metrics.controlHeight(36))
            .background(shape.fill(isCurrent ? Color.white.opacity(0.10) : .clear))
            .overlay(alignment: .leading) {
                if isCurrent { Capsule().fill(RadarGlass.amber).frame(width: 3).padding(.vertical, metrics.space(6)) }
            }
            .contentShape(shape)
            .miniBoxFocusRing(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.title), \(entry.status.label), de \(entry.source)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// The status dot: filled for the item on stage, with a ring in its status color.
struct TickerTheaterMapDot: View {
    @Environment(\.miniboxScale) private var metrics
    let status: TickerTheaterMapEntry.Status
    let isCurrent: Bool

    var body: some View {
        let size = metrics.space(isCurrent ? 11 : 9)
        Circle().fill(status == .report ? Color.clear : status.color)
            .overlay(Circle().strokeBorder(status.color, lineWidth: status == .report ? 1.5 : 0))
            .frame(width: size, height: size)
            .padding(metrics.space(3))
            .overlay(Circle().strokeBorder(isCurrent ? RadarGlass.primary : .clear, lineWidth: 1.5))
            .accessibilityHidden(true)
    }
}

/// "Itens do Radar" collapsed to dots, in the top bar: one dot per item, the one on stage ringed. A narrow window
/// and a stage without a column always get this form.
struct TickerTheaterMapDots: View {
    @Environment(\.miniboxScale) private var metrics
    let entries: [TickerTheaterMapEntry]
    let currentID: UUID?
    let onSelect: (UUID) -> Void
    /// How many dots show around the current one; a narrow bar shows fewer (W16W).
    var limit = TickerTheaterMap.maxDots

    var body: some View {
        let shown = TickerTheaterMap.dotWindow(entries, current: currentID, limit: limit)
        let position = (entries.firstIndex { $0.id == currentID }).map { $0 + 1 }
        HStack(spacing: 0) {
            ForEach(Array(shown)) { entry in
                Button { onSelect(entry.id) } label: {
                    TickerTheaterMapDot(status: entry.status, isCurrent: entry.id == currentID)
                        .frame(width: metrics.controlHeight(22), height: metrics.controlHeight(28))
                        .contentShape(Rectangle())
                        .miniBoxFocusRing(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control))
                }
                .buttonStyle(.plain)
                .miniBoxIconLabel(name: "\(entry.title) · \(entry.status.label)", side: .bottom)
                .accessibilityAddTraits(entry.id == currentID ? .isSelected : [])
            }
            if let position {
                Text("\(position) de \(entries.count)").monospacedDigit()
                    .font(metrics.font(12, weight: .medium)).foregroundStyle(RadarGlass.secondary)
                    .padding(.leading, metrics.space(4)).fixedSize()
            }
        }
        .padding(.horizontal, metrics.space(4))
        .background(Capsule().fill(Color.white.opacity(0.05)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Itens do Radar, \(entries.count)")
    }
}

/// OK and Arquivar for a report on the Teatro, where the reply box sits. Return is OK, E or ⌫ is Arquivar (the
/// Radar's archive key), ⌘Z undoes either. While the AI's decisions wait in the dock, only Arquivar shows.
struct TickerTheaterReportBar: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let acknowledgedAt: Date?
    var showsOK = true
    let onOK: () -> Void
    let onArchive: () -> Void

    var body: some View {
        HStack(spacing: metrics.space(10)) {
            if !showsOK {
                EmptyView()
            } else if let acknowledgedAt {
                HStack(spacing: metrics.space(8)) {
                    Image(systemName: "checkmark.circle.fill").font(metrics.iconFont(16, weight: .semibold))
                        .foregroundStyle(RadarGlass.metric)
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text("OK · marcado como lido " + TheaterAge.format(acknowledgedAt, now: context.date))
                            .font(metrics.font(14, weight: .semibold)).foregroundStyle(RadarGlass.primary).lineLimit(1)
                    }
                }
                .frame(minHeight: metrics.controlHeight(32))
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            } else {
                Button(action: onOK) { Label("OK, li", systemImage: "checkmark") }
                    // Secondary, not primary: the primary fill is vermilion, and red reads as danger
                    // for the most harmless action in the Teatro.
                    .buttonStyle(.miniBoxSecondary).controlSize(.large)
                    .help("Marca como lido e passa ao próximo item (Return). ⌘Z desfaz.")
                    .accessibilityHint("Marca o relatório como lido e passa ao próximo. Atalho Return. Comando Z desfaz.")
            }
            Button(action: onArchive) { Label("Arquivar", systemImage: "archivebox") }
                .buttonStyle(.miniBoxSecondary).controlSize(.large)
                .help("Arquivar e passar ao próximo item (E ou ⌫). ⌘Z desfaz.")
                .accessibilityHint("Arquiva o relatório. Atalho E. Comando Z desfaz.")
        }
        .fixedSize()
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: acknowledgedAt)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: showsOK)
    }
}

// MARK: - Keys

/// The Teatro's keys, the Radar's own: ↓ or J next item, ↑ or K previous, E / ⌫ / Delete archive, ⌘Z undo the
/// last archive or OK, and Return = OK on a report. None of them fires while the user types.
enum TickerTheaterKeys {
    enum Command: Equatable { case next, previous, ok, archive, undoArchive }

    static func command(key: String?, keyCode: UInt16, modifiers: NSEvent.ModifierFlags, typing: Bool) -> Command? {
        let mods = modifiers.intersection([.command, .option, .control, .shift])
        if mods == .command, key?.lowercased() == "z" { return typing ? nil : .undoArchive }
        guard !typing, mods.isEmpty else { return nil }
        if keyCode == 36 || keyCode == 76 { return .ok }
        switch key?.lowercased() {
        case "j", "\u{f701}": return .next
        case "k", "\u{f700}": return .previous
        case "e", "\u{7f}", "\u{8}", "\u{f728}": return .archive
        default: return nil
        }
    }
}

@MainActor private final class TickerTheaterKeyBox {
    var handle: (@MainActor (TickerTheaterKeys.Command) -> Bool)?
}

private struct TickerTheaterKeyMonitor: ViewModifier {
    let handle: @MainActor (TickerTheaterKeys.Command) -> Bool
    @State private var host = TickerHostWindowBox()
    @State private var box = TickerTheaterKeyBox()
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        // The newest handler, so a key always acts on the item on stage now.
        box.handle = handle
        return content
            .background(TickerHostWindowBinder(box: host).frame(width: 0, height: 0))
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [host, box] event in
                    let used = MainActor.assumeIsolated { () -> Bool in
                        guard let window = host.window, window === event.window, window.isKeyWindow,
                              let command = TickerTheaterKeys.command(
                                key: event.charactersIgnoringModifiers, keyCode: event.keyCode,
                                modifiers: event.modifierFlags, typing: TickerLensKeys.isTyping(window.firstResponder)),
                              !(event.isARepeat && command == .archive) else { return false }
                        return box.handle?(command) ?? false
                    }
                    return used ? nil : event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}

extension View {
    /// The Teatro's item keys at window level. `handle` returns true when it used the key.
    func tickerTheaterKeys(_ handle: @escaping @MainActor (TickerTheaterKeys.Command) -> Bool) -> some View {
        modifier(TickerTheaterKeyMonitor(handle: handle))
    }
}
