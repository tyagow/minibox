import AppKit

@MainActor
public extension NSWindow {
    /// Shows this window on the desktop that the user looks at, also over an app in full screen.
    ///
    /// When an app becomes active, macOS goes to the desktop of its windows. MiniBox must never move the user to
    /// another desktop, so the window comes here first and the app becomes active after that.
    func showHere() {
        prepareForCurrentSpace()
        if isMiniaturized { deminiaturize(nil) }
        orderFrontRegardless()
        makeKey()
        NSApp?.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    internal func prepareForCurrentSpace() {
        if !collectionBehavior.contains(.canJoinAllSpaces) {
            collectionBehavior.remove([.fullScreenPrimary, .managed])
            collectionBehavior.insert([.moveToActiveSpace, .fullScreenAuxiliary])
        }
    }
}
