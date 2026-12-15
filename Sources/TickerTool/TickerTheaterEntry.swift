import AppKit
import MiniBoxCore
import SwiftUI

/// The one way into Teatro, the same from the main window's Radar and from the detached one:
/// a visible "Teatro" icon in the top bar of every Radar window, ⌘⇧T while any Radar window is key, and the voice
/// command. Every entry calls `TickerHUDController.openTheater(_:)`; nothing else opens the Teatro window.
enum TickerTheaterEntry {
    static let title = MiniBoxTheaterEntry.title
    static let symbol = MiniBoxTheaterEntry.symbol
    static let keycap = MiniBoxTheaterEntry.keycap
    static let hint = "Abre no Teatro o card aberto ou, sem card aberto, o primeiro que precisa de você."
    /// The name of the mask on every Foco card (W16W): that card, on stage, in the same window.
    static let cardName = "Abrir no Teatro"

    /// ⌘⇧T, exactly. It types nothing, so it also works while the reply field has focus.
    static func isShortcut(modifiers: NSEvent.ModifierFlags, key: String?) -> Bool {
        modifiers.intersection([.command, .option, .control, .shift]) == [.command, .shift] && key?.lowercased() == "t"
    }

    /// The card Teatro opens: the open card; else the card in front of the Foco; else the one the thin bar leads with
    /// (a question that blocks an agent, then the first that needs you, then a new arrival); else the first card shown.
    static func target(selected: TickerItem?, front: TickerItem?, incoming: TickerItem?,
                       waiting: [TickerItem], shown: [TickerItem]) -> TickerItem? {
        selected ?? front ?? incoming.flatMap { $0.hasPendingInteraction ? $0 : nil } ?? waiting.first ?? incoming
            ?? shown.first { $0.hasPendingInteraction } ?? shown.first
    }
}

extension TickerHUDController {
    /// Teatro always speaks through the detached Radar's controller (see `theaterOwner`), whichever Radar opened it.
    var theaterController: TickerHUDController { theaterOwner ?? self }

    var theaterTarget: TickerItem? {
        // In the Teatro lens the card on stage stays the target: ⌘⇧T and the 🎭 icons keep it.
        if let id = theaterLens?.navigator.itemID, let staged = store.items.first(where: { $0.id == id }) { return staged }
        let selected = state.selectedItemID.flatMap { id in
            store.items.first { $0.id == id } ?? store.archivedItems.first { $0.id == id }
        }
        let shown = displayItems
        return TickerTheaterEntry.target(
            selected: selected,
            front: layout.view == .focus ? focusOrder.item(at: 0) : nil,
            incoming: incomingDecision,
            waiting: shown.filter { reader.placement($0) == .needsYou },
            shown: shown)
    }

    /// The only call that opens Teatro. Without an item it opens `theaterTarget`. In the main window, while its Radar is
    /// on screen, the card goes on stage in that same window, in the Teatro lens (W16W). Elsewhere (the detached Radar)
    /// the Teatro window opens on the screen of the Radar that asked. Either way the conversation runs through
    /// `theaterController`.
    func openTheater(_ item: TickerItem? = nil) {
        guard let item = item ?? theaterTarget else { return }
        if hostsTheaterInWindow {
            showTheaterLens(item)
            return
        }
        TickerTheaterWindowController.shared.open(item: item, controller: theaterController, screen: anchorScreen)
    }

    /// The main window's glass bar shows this while the Radar is on screen.
    var theaterPlaceTool: MiniBoxPlaceTool {
        MiniBoxPlaceTool(id: "radar.teatro", symbol: TickerTheaterEntry.symbol, name: TickerTheaterEntry.title,
                         shortcut: TickerTheaterEntry.keycap, isEnabled: theaterTarget != nil) { [weak self] in
            self?.openTheater()
        }
    }
}

/// The Teatro icon of a Radar's top bar: always there, dimmed only when the Radar has no card at all.
struct TickerTheaterButton: View {
    let controller: TickerHUDController
    /// A window that shows one card (the fluid reading, a lens) opens that card.
    var item: TickerItem?

    var body: some View {
        let enabled = item != nil || controller.theaterTarget != nil
        MiniBoxBarButton(TickerTheaterEntry.title, symbol: TickerTheaterEntry.symbol, keycap: TickerTheaterEntry.keycap,
                         help: TickerTheaterEntry.hint, color: RadarGlass.amber, isIconOnly: true) {
            controller.openTheater(item)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

/// The card a window shows right now, read when ⌘⇧T is pressed (a fluid reading swaps cards without reappearing).
private final class TickerTheaterShortcutBox {
    var itemID: UUID?
}

/// ⌘⇧T for the whole window that holds this view, whatever has focus inside it: the list, a card or the reply field.
private struct TickerTheaterShortcut: ViewModifier {
    let controller: TickerHUDController?
    var itemID: UUID?
    @State private var host = TickerHostWindowBox()
    @State private var shown = TickerTheaterShortcutBox()
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .background(TickerHostWindowBinder(box: host).frame(width: 0, height: 0))
            .onChange(of: itemID, initial: true) { _, id in shown.itemID = id }
            .onAppear {
                guard monitor == nil, controller != nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [host, shown, controller] event in
                    guard let controller, let window = host.window, window === event.window, window.isKeyWindow,
                          TickerTheaterEntry.isShortcut(modifiers: event.modifierFlags, key: event.charactersIgnoringModifiers)
                    else { return event }
                    let item = shown.itemID.flatMap { id in controller.store.items.first { $0.id == id } }
                    controller.openTheater(item)
                    return nil
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}

extension View {
    /// Applies ⌘⇧T at window level. Put it once on the root of every Radar window; a window that shows one card
    /// passes that card's id.
    func tickerTheaterShortcut(_ controller: TickerHUDController?, itemID: UUID? = nil) -> some View {
        modifier(TickerTheaterShortcut(controller: controller, itemID: itemID))
    }
}
