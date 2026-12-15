import AppKit
import TickerTool

/// Plain 1 to 5 choose the Radar's lens in the main window, as they do in the detached Radar, and as the segment's
/// tooltips say. Only while the Radar is the place on screen and nothing in the window types: a field, the composer,
/// Comentar. Chat, Estúdio, Replay, SnapShot and Ajustes keep every digit.
@MainActor
enum MainRadarKeys {
    /// True when the key chose a lens and must go no further.
    static func route(_ event: NSEvent, in window: NSWindow, place: MainPlace, radar: TickerHUDController?) -> Bool {
        guard event.type == .keyDown else { return false }
        return route(key: event.charactersIgnoringModifiers, modifiers: event.modifierFlags,
                     responder: window.firstResponder, place: place, radar: radar)
    }

    static func route(key: String?, modifiers: NSEvent.ModifierFlags, responder: NSResponder?,
                      place: MainPlace, radar: TickerHUDController?) -> Bool {
        guard place == .radar, let radar else { return false }
        return radar.chooseLens(key: key, modifiers: modifiers, typing: TickerLensKeys.isTyping(responder))
    }
}
