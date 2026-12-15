import AppKit
import MiniBoxCore
import SwiftUI

// MARK: - The Teatro lens of the main window (W16W)

/// Tiago, 2026-12-15, option "C · As duas coisas": Teatro opens inside the Veto window, as a Radar lens beside Lista,
/// Colunas, Foco, Novidades and Caminhos, and every Foco card carries a mask that puts that card on stage. The stage is
/// the Teatro window's own view (`TickerTheaterStageView`) on the same controller path (`theaterController`); only the
/// host changes. The detached Radar keeps the Teatro window.
@MainActor
final class TickerTheaterLensState {
    /// Which card is on stage. ↑ ↓, the map, OK and Arquivar switch it in place, as in the Teatro window.
    let navigator: TickerTheaterNavigator
    /// The lens the Teatro came from. It stays the saved lens while the Teatro is shown, so a relaunch opens there.
    let returnView: TickerHUDPresentation
    /// The card that was in front of the Foco: Esc puts the Foco back on it.
    let returnFocusID: UUID?

    init(itemID: UUID, returnView: TickerHUDPresentation, returnFocusID: UUID?) {
        navigator = TickerTheaterNavigator(itemID: itemID)
        self.returnView = returnView
        self.returnFocusID = returnFocusID
    }

    /// Esc in the Teatro lens. First the Radar's order on the stage's card (the large viewer, then a choice in its undo
    /// window: cancelled, nothing sent, the stage stays); then, unless the user types, back to the lens the Teatro came
    /// from. Returns true when Esc was used.
    static func escape(controller: TickerHUDController, itemID: UUID?, typing: Bool,
                       viewer: TickerEscapeOrder.Viewer = .shared, leave: () -> Void) -> Bool {
        if TickerEscapeOrder.handleEscape(controller: controller, onlyItemID: itemID, viewer: viewer) { return true }
        guard !typing else { return false }
        leave()
        return true
    }

    /// The back icon's name: "Voltar ao Foco", "Voltar à Lista"…
    nonisolated static func backName(to view: TickerHUDPresentation) -> String {
        switch view {
        case .focus: "Voltar ao Foco"
        case .list: "Voltar à Lista"
        case .columns: "Voltar às Colunas"
        case .recap: "Voltar às Novidades"
        case .paths: "Voltar aos Caminhos"
        case .bar, .theater: "Voltar ao Radar"
        }
    }
}

extension TickerHUDController {
    /// True while the main window shows this Radar: Teatro then opens in that window, never in a second one.
    var hostsTheaterInWindow: Bool {
        guard place == .main, let host = surfaceHost else { return false }
        // A window that is bound but hidden does not count; a surface not yet bound to its window does.
        return host.window?.isVisible != false
    }

    /// The lens the segment shows as chosen: Teatro while a card is on stage, else the saved lens.
    var shownLens: TickerHUDPresentation { theaterLens == nil ? layout.view : .theater }

    /// Puts `item` on stage in the main window. Already in the Teatro, the stage switches to it in place.
    func showTheaterLens(_ item: TickerItem) {
        defer { raiseSurfaceWindow() }
        if let lens = theaterLens {
            lens.navigator.select(item.id)
            return
        }
        // A card open over the Foco comes back as the card in front, as when Foco is chosen again.
        if layout.view == .focus, let selected = state.selectedItemID { focusPreviewID = selected }
        let front = layout.view == .focus ? focusOrder.item(at: 0)?.id : nil
        if state.selectedItemID != nil { closeDetail() }
        theaterLens = TickerTheaterLensState(itemID: item.id, returnView: layout.view, returnFocusID: front)
    }

    /// Esc, the back icon or the end of the Radar: the lens the Teatro came from, on the same Foco card.
    func leaveTheaterLens() {
        guard let lens = theaterLens else { return }
        theaterLens = nil
        if lens.returnView == .focus, let id = lens.returnFocusID, displayItems.contains(where: { $0.id == id }) {
            focusPreviewID = id
        }
    }

    /// A Teatro asked from a desk card or by voice brings the main window forward.
    private func raiseSurfaceWindow() {
        guard let window = surfaceHost?.window, window.isVisible, !window.isKeyWindow else { return }
        window.makeKeyAndOrderFront(nil)
    }
}

/// What the stage changes when it lives in the main window: a back icon in place of the window controls, the Radar's
/// lens segment at the end of its top bar (one bar above the content) and no window glass of its own.
struct TickerTheaterInWindow {
    let backName: String
    let lenses: AnyView
    /// The width the main window gives the stage, so a narrow one lays its top bar on two rows.
    var width: CGFloat = .infinity

    /// From this width (in points at text 1.0) the top bar holds everything on one row; below it, two rows.
    static let oneRowFrom: CGFloat = 1_200
}

/// The Teatro lens: the Teatro window's stage, in the main window's content area, beside the Radar's rail.
struct TickerTheaterLensView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let controller: TickerHUDController
    let lens: TickerTheaterLensState
    let lenses: AnyView

    /// The controller the stage speaks through: the same one as the Teatro window (`theaterController`), so answers,
    /// the undo window, the map, OK, Arquivar and the conversation take one path whichever host shows them.
    var speaker: TickerHUDController { controller.theaterController }

    var body: some View {
        let speaker = speaker
        let itemID = lens.navigator.itemID
        GeometryReader { proxy in
            TickerTheaterStageView(itemID: itemID, controller: speaker, onToggleNativeFullScreen: {},
                                   onClose: { controller.leaveTheaterLens() }, navigator: lens.navigator,
                                   inWindow: TickerTheaterInWindow(backName: TickerTheaterLensState.backName(to: lens.returnView),
                                                                   lenses: lenses, width: proxy.size.width))
                .id(itemID)
                .transition(TickerTheaterOpening.swap(reduceMotion: reduceMotion))
        }
        .tickerTheaterLensEscape(speaker, itemID: itemID) { controller.leaveTheaterLens() }
    }
}

// MARK: - Esc

@MainActor private final class TickerTheaterLensEscapeBox {
    var itemID: UUID?
    var leave: (@MainActor () -> Void)?
}

/// Esc in the Teatro lens, whatever has focus in the main window: first the Radar's Esc order on the stage's card
/// (the large viewer, then a choice in its undo window), then back to the lens the Teatro came from. While the user
/// types, Esc stays with the field.
private struct TickerTheaterLensEscape: ViewModifier {
    let controller: TickerHUDController
    let itemID: UUID
    let leave: @MainActor () -> Void
    @State private var host = TickerHostWindowBox()
    @State private var box = TickerTheaterLensEscapeBox()
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        box.itemID = itemID
        box.leave = leave
        return content
            .background(TickerHostWindowBinder(box: host).frame(width: 0, height: 0))
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [host, box, controller] event in
                    let used = MainActor.assumeIsolated { () -> Bool in
                        guard let window = host.window, window === event.window, window.isKeyWindow,
                              event.keyCode == TickerEscapeOrder.escapeKeyCode,
                              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
                        return TickerTheaterLensState.escape(controller: controller, itemID: box.itemID,
                                                             typing: TickerLensKeys.isTyping(window.firstResponder)) { box.leave?() }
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
    func tickerTheaterLensEscape(_ controller: TickerHUDController, itemID: UUID, leave: @escaping @MainActor () -> Void) -> some View {
        modifier(TickerTheaterLensEscape(controller: controller, itemID: itemID, leave: leave))
    }

    /// The Teatro window wears its own glass; inside the main window the main window's glass is already behind it.
    @ViewBuilder func tickerTheaterShell(inWindow: Bool) -> some View {
        if inWindow { self } else { self.miniBoxWindowShell(.system) }
    }

    /// The Teatro window moves from its top bar; inside the main window the main window's glass bar is the header (R11).
    @ViewBuilder func tickerTheaterDragHandle(inWindow: Bool) -> some View {
        if inWindow { self } else { self.miniBoxWindowDragHandle(zoomOnDoubleClick: true) }
    }
}

// MARK: - The mask on every Foco card

/// The mask of a Foco card (`TickerTheaterEntry.cardName`): one click puts this card on stage. In the main window that is the Teatro lens of the same
/// window; in the detached Radar it is the Teatro window, as every other entry there.
struct TickerTheaterCardMask: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let controller: TickerHUDController
    let item: TickerItem
    @State private var hovering = false

    var body: some View {
        let side = metrics.controlHeight(30)
        Button { controller.openTheater(item) } label: {
            Image(systemName: TickerTheaterEntry.symbol)
                .font(metrics.iconFont(15, weight: .semibold))
                .foregroundStyle(RadarGlass.amber)
                .frame(width: side, height: side)
                .background(RadarGlass.smoke, in: Circle())
                .background(hovering ? RadarGlass.smokeHighlight : .clear, in: Circle())
                .overlay(Circle().strokeBorder(hovering ? RadarGlass.amber.opacity(0.55) : RadarGlass.hairline, lineWidth: 0.5))
                .scaleEffect(hovering && !reduceMotion ? 1.06 : 1)
                .miniBoxFocusRing(cornerRadius: side / 2, outset: 0)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: TickerTheaterEntry.cardName, shortcut: TickerTheaterEntry.keycap, side: .bottom)
        .onHover { inside in
            withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.pop) { hovering = inside }
        }
        .tickerRadarFrame("mask." + item.id.uuidString)
    }
}
