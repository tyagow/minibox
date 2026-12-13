import AppKit
import MiniBoxCore
import SwiftUI

/// The main window: it opens where the user left it, and always on a screen that is there.
@MainActor
final class MainWindowController {
    nonisolated static let minimum = NSSize(width: 980, height: 640)
    private static let frameName = "MiniBoxHubWindowV2"

    let navigation: MainNavigation
    private let makeView: () -> AnyView
    private var window: NSWindow?

    init(navigation: MainNavigation, makeView: @escaping () -> AnyView) {
        self.navigation = navigation
        self.makeView = makeView
    }

    func toggle() {
        if let window, window.isVisible, window.isKeyWindow, NSApp.isActive { window.orderOut(nil) } else { show() }
    }

    func show(_ place: MainPlace? = nil) {
        if let place { navigation.open(place) }
        let window = window ?? makeWindow()
        self.window = window
        let frame = Self.recovered(window.frame, screens: NSScreen.screens.map(\.visibleFrame))
        if frame != window.frame { window.setFrame(frame, display: true) }
        window.showHere()
    }

    private func makeWindow() -> NSWindow {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: min(1240, visible.width * 0.88), height: min(800, visible.height * 0.88))
        let origin = NSPoint(
            x: (visible.midX - size.width / 2).rounded(),
            y: (visible.midY - size.height / 2).rounded()
        )
        let window = NSWindow(contentRect: NSRect(origin: origin, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "MiniBox"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(MiniBoxTheme.Obsidian.canvas)
        window.minSize = Self.minimum
        window.setFrameAutosaveName(Self.frameName)
        let host = NSHostingView(rootView: makeView())
        host.sizingOptions = []
        window.contentView = host
        MiniBoxWindowDragInstaller.install(on: window)
        return window
    }

    /// Keeps the window cleanly inside a visible screen (never half off-screen), preferring the screen with the most overlap.
    nonisolated static func recovered(_ frame: NSRect, screens: [NSRect], minimum: NSSize = minimum) -> NSRect {
        guard !screens.isEmpty else { return frame }
        var size = NSSize(width: max(frame.width, minimum.width), height: max(frame.height, minimum.height))
        let fitsCleanly = screens.contains { screen in
            screen.contains(frame)
        }
        if fitsCleanly, size == frame.size { return frame }

        // Prefer the screen with the largest intersection area; fall back to nearest screen center.
        let home = screens.max { lhs, rhs in
            let la = lhs.intersection(frame)
            let ra = rhs.intersection(frame)
            let lArea = la.isNull ? 0 : la.width * la.height
            let rArea = ra.isNull ? 0 : ra.width * ra.height
            if lArea != rArea { return lArea < rArea }
            let ld = hypot(lhs.midX - frame.midX, lhs.midY - frame.midY)
            let rd = hypot(rhs.midX - frame.midX, rhs.midY - frame.midY)
            return ld > rd
        } ?? screens[0]

        size = NSSize(width: min(size.width, home.width), height: min(size.height, home.height))
        let clampedX = min(max(frame.minX, home.minX), home.maxX - size.width)
        let clampedY = min(max(frame.maxY - size.height, home.minY), home.maxY - size.height)
        return NSRect(x: clampedX.rounded(), y: clampedY.rounded(), width: size.width.rounded(), height: size.height.rounded())
    }
}
