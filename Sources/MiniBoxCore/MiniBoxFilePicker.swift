import AppKit

/// Opens a file or folder picker the way macOS expects it.
///
/// macOS draws the open panel in a separate process. Forcing it to the front with `showHere()` and then blocking
/// with `runModal()` placed it off screen, half past the right edge, and it closed at once (Tiago, 2026-12-14,
/// adding a folder to the Chat). Here the panel keeps its own position and never blocks the app. It never activates MiniBox: the click that
/// opened it already did, and only `showHere()` may activate the app (WindowFrontTests).
@MainActor
public enum MiniBoxFilePicker {
    /// Shows `panel` and calls `completion` once with the chosen URLs, or an empty list when the user cancels.
    public static func open(_ panel: NSOpenPanel, completion: @escaping @MainActor ([URL]) -> Void) {
        panel.level = .modalPanel
        panel.begin { response in
            let urls = response == .OK ? panel.urls : []
            MainActor.assumeIsolated { completion(urls) }
        }
    }
}
