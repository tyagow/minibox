import AppKit
import MiniBoxCore
import SwiftUI

// MARK: - Lens keys

/// Plain 1 to 5 choose the Radar's lens, in the order of the segment's icons, in the detached Radar and in the main
/// window. A key never leaves a place where the user types: a field, the composer, Comentar or the Chat.
public enum TickerLensKeys {
    /// The lens a key chooses, or nil when the key belongs to someone else.
    public static func lens(key: String?, modifiers: NSEvent.ModifierFlags, typing: Bool) -> TickerHUDPresentation? {
        guard !typing, modifiers.intersection([.command, .option, .control, .shift]).isEmpty,
              let key, let number = Int(key), String(number) == key else { return nil }
        let lenses = TickerHUDPresentation.radarModes
        return lenses.indices.contains(number - 1) ? lenses[number - 1] : nil
    }

    /// True while a text field, a text view or a field editor has the keyboard.
    @MainActor public static func isTyping(_ responder: NSResponder?) -> Bool {
        responder is NSText || responder is NSTextField
    }
}

extension TickerHUDController {
    /// The lens keys of a window that hosts this Radar. Returns true when the key chose a lens.
    @discardableResult
    public func chooseLens(key: String?, modifiers: NSEvent.ModifierFlags, typing: Bool) -> Bool {
        guard let lens = TickerLensKeys.lens(key: key, modifiers: modifiers, typing: typing) else { return false }
        present(lens)
        return true
    }
}

// MARK: - Esc order

/// One order for Esc in every Radar window (W16I, 2026-12-15). The first step that applies uses Esc; no later one runs.
/// 1. The large visual viewer is open: Esc closes the viewer, nothing else.
/// 2. A choice waits in its undo window ("Enviando… Desfazer"): Esc cancels it. The card stays and nothing is sent.
/// 3. Otherwise the window's own Esc: back from an open item, the Foco deck, closing the Teatro.
@MainActor
enum TickerEscapeOrder {
    enum Step: Equatable {
        case closeViewer
        case cancelChoice(UUID)
        case existing
    }

    /// The large viewer, as the order sees it. Tests give their own.
    struct Viewer {
        var isOpen: @MainActor () -> Bool
        var close: @MainActor () -> Void

        static var shared: Viewer {
            Viewer(isOpen: { MiniBoxVisualViewer.shared.isOpen }, close: { MiniBoxVisualViewer.shared.close() })
        }
    }

    static let escapeKeyCode: UInt16 = 53

    /// Which step Esc takes. `onlyItemID` is the one card a window shows (the Teatro): only its choice can be cancelled
    /// there. A list window prefers the open item's choice, then the latest one started.
    static func step(viewerOpen: Bool, pending: [TickerPendingChoice], onlyItemID: UUID?, openItemID: UUID?) -> Step {
        if viewerOpen { return .closeViewer }
        let candidates = onlyItemID.map { only in pending.filter { $0.itemID == only } } ?? pending
        if let open = openItemID, candidates.contains(where: { $0.itemID == open }) { return .cancelChoice(open) }
        if let latest = candidates.max(by: { $0.startedAt < $1.startedAt }) { return .cancelChoice(latest.itemID) }
        return .existing
    }

    /// Runs the first step that applies. True means Esc is used up and no later handler sees it.
    @discardableResult
    static func handleEscape(controller: TickerHUDController, onlyItemID: UUID?, viewer: Viewer = .shared) -> Bool {
        switch step(viewerOpen: viewer.isOpen(), pending: Array(controller.choiceUndo.pending.values),
                    onlyItemID: onlyItemID, openItemID: controller.state.selectedItemID) {
        case .closeViewer:
            viewer.close()
            return true
        case let .cancelChoice(id):
            controller.choiceUndo.cancel(id)
            return true
        case .existing:
            return false
        }
    }

    /// The key monitor of a Radar window: Esc pressed in `window` goes through the order, every other key passes.
    /// Returns nil when the order used the event.
    static func filter(_ event: NSEvent, window: NSWindow?, controller: TickerHUDController, onlyItemID: UUID?,
                       viewer: Viewer = .shared) -> NSEvent? {
        guard event.type == .keyDown, event.keyCode == escapeKeyCode, let window,
              event.windowNumber == window.windowNumber else { return event }
        return handleEscape(controller: controller, onlyItemID: onlyItemID, viewer: viewer) ? nil : event
    }
}

@MainActor private final class TickerEscapeItemBox { var itemID: UUID? }

/// Installs the Esc order on the window that holds this view. A local monitor runs before AppKit hands Esc to a
/// button's shortcut, a focused row or the window, so the order holds whatever has focus.
private struct TickerEscapeOrderModifier: ViewModifier {
    let controller: TickerHUDController
    var onlyItemID: UUID?
    @State private var host = TickerHostWindowBox()
    @State private var shown = TickerEscapeItemBox()
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .background(TickerHostWindowBinder(box: host).frame(width: 0, height: 0))
            .onChange(of: onlyItemID, initial: true) { _, id in shown.itemID = id }
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [host, shown, controller] event in
                    MainActor.assumeIsolated {
                        TickerEscapeOrder.filter(event, window: host.window, controller: controller, onlyItemID: shown.itemID) == nil
                    } ? nil : event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}

extension View {
    /// The Esc order of a Radar window. Put it once on the root of each Radar window; a window that shows one card
    /// passes that card's id.
    func tickerEscapeOrder(_ controller: TickerHUDController, onlyItemID: UUID? = nil) -> some View {
        modifier(TickerEscapeOrderModifier(controller: controller, onlyItemID: onlyItemID))
    }
}
