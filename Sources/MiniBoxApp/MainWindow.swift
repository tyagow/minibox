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
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: min(1240, visible.width * 0.88), height: min(800, visible.height * 0.88))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "MiniBox"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(MiniBoxTheme.Obsidian.canvas)
        window.minSize = Self.minimum
        window.center()
        window.setFrameAutosaveName(Self.frameName)
        let host = NSHostingView(rootView: makeView())
        host.sizingOptions = []
        window.contentView = host
        MiniBoxWindowDragInstaller.install(on: window)
        return window
    }

    /// The same frame while the user can reach its header. Otherwise the nearest place on a screen that exists.
    nonisolated static func recovered(_ frame: NSRect, screens: [NSRect], minimum: NSSize = minimum) -> NSRect {
        guard !screens.isEmpty else { return frame }
        var size = NSSize(width: max(frame.width, minimum.width), height: max(frame.height, minimum.height))
        let header = NSRect(x: frame.minX, y: frame.maxY - 44, width: frame.width, height: 44)
        let isReachable = screens.contains { screen in
            let seen = screen.intersection(header)
            return seen.width >= 160 && seen.height >= 30
        }
        if isReachable, size == frame.size { return frame }
        func distance(_ screen: NSRect) -> CGFloat { hypot(screen.midX - frame.midX, screen.midY - frame.midY) }
        let home = screens.min { distance($0) < distance($1) } ?? screens[0]
        size = NSSize(width: min(size.width, home.width), height: min(size.height, home.height))
        return NSRect(x: min(max(frame.minX, home.minX), home.maxX - size.width),
                      y: min(max(frame.maxY - size.height, home.minY), home.maxY - size.height), width: size.width, height: size.height)
    }
}

/// The present settings screen inside the main window.
struct MainSettingsPage: View {
    let registry: MiniAppRegistry
    let navigation: SettingsNavigationModel
    let onDockPolicyChanged: (Bool) -> Void
    let onMenuBarStyleChanged: () -> Void
    let onOpenChangelog: () -> Void

    var body: some View {
        SettingsView(registry: registry, navigation: navigation, onDockPolicyChanged: onDockPolicyChanged,
                     onMenuBarStyleChanged: onMenuBarStyleChanged, onOpenChangelog: onOpenChangelog)
    }
}
