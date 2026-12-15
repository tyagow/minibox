import AppKit
import MiniBoxCore
import SwiftUI

/// The main window, a crystal glass shell: it opens where the user left it, and always on a screen that is there.
@MainActor
final class MainWindowController {
    nonisolated static let minimum = NSSize(width: 720, height: 560)

    let navigation: MainNavigation
    private let makeView: () -> AnyView
    /// Plain keys of the place on screen, before the focused view sees them (the Radar's lens keys, MainRadarKeys).
    private let routeKey: @MainActor (NSEvent, NSWindow) -> Bool
    private var window: NSWindow?
    private var lightObservers: [NSObjectProtocol] = []

    init(navigation: MainNavigation, routeKey: @escaping @MainActor (NSEvent, NSWindow) -> Bool = { _, _ in false },
         makeView: @escaping () -> AnyView) {
        self.navigation = navigation
        self.routeKey = routeKey
        self.makeView = makeView
    }

    func toggle() {
        if let window, window.isVisible, window.isKeyWindow, NSApp.isActive { window.orderOut(nil) } else { show() }
    }

    func show(_ place: MainPlace? = nil) {
        if let place { navigation.open(place) }
        let window = window ?? makeWindow()
        self.window = window
        // Always the monitor under the pointer, at the place last left there. An open window on another
        // monitor used to come forward over there, out of sight.
        MiniBoxWindowPolicy.shared.show(window, on: MiniBoxWindowPolicy.currentScreen)
        Self.centerTrafficLights(in: window)
    }

    private func makeWindow() -> NSWindow {
        let visible = MiniBoxWindowPolicy.currentScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: min(1240, MiniBoxWindowLayout.grid(visible.width * 0.88)),
                          height: min(800, MiniBoxWindowLayout.grid(visible.height * 0.88)))
        let window = MainShellWindow(contentRect: MiniBoxWindowLayout.centered(size, in: visible),
                                     styleMask: MiniBoxWindowPolicy.style, backing: .buffered, defer: false)
        window.routeKey = { [routeKey, weak window] event in window.map { routeKey(event, $0) } ?? false }
        window.title = "Veto"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        // AppKit samples behind the clear host and draws the outer shadow around its non-opaque silhouette.
        window.isOpaque = false
        window.backgroundColor = .clear
        let host = NSHostingView(rootView: makeView())
        host.sizingOptions = []
        // Mask the AppKit blur as well as the SwiftUI content. AppKit owns the outer window shadow.
        host.wantsLayer = true
        host.layer?.cornerRadius = MiniBoxTheme.GlassShell.windowRadius
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        window.contentView = host
        MiniBoxWindowDragInstaller.install(on: window)
        MiniBoxWindowPolicy.shared.install(window, key: "minibox.shell.main", minimum: Self.minimum)
        // AppKit lays the window buttons out again after a resize or full screen; put them back in the glass bar each time.
        for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification, NSWindow.didExitFullScreenNotification,
                     NSWindow.didBecomeKeyNotification] {
            lightObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated { if let window { Self.centerTrafficLights(in: window) } }
            })
        }
        Self.centerTrafficLights(in: window)
        return window
    }

    /// The height of the glass bar the window buttons sit in, at 100% text.
    nonisolated static let trafficLightBarHeight: CGFloat = 44
    /// The bar height each window last reported; larger text makes the bar taller.
    private static var barHeights: [ObjectIdentifier: CGFloat] = [:]

    /// Called by the glass bar with its real height, so the buttons follow the text size.
    static func setBarHeight(_ height: CGFloat, for window: NSWindow) {
        guard height > 0, barHeights[ObjectIdentifier(window)] != height else { return }
        barHeights[ObjectIdentifier(window)] = height
        centerTrafficLights(in: window)
    }

    /// Centers the close, minimize and zoom buttons on the 44 pt glass bar, 14 pt from the left edge.
    static func centerTrafficLights(in window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton), let container = close.superview?.superview else { return }
        let height = barHeights[ObjectIdentifier(window)] ?? trafficLightBarHeight
        var frame = container.frame
        frame.size.height = height
        frame.origin.y = window.frame.height - height
        if container.frame != frame { container.frame = frame }
        let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for (index, type) in buttons.enumerated() {
            guard let button = window.standardWindowButton(type) else { continue }
            let origin = trafficLightOrigin(index: index, buttonSize: button.frame.size, superviewHeight: button.superview?.frame.height ?? height,
                                            barHeight: height)
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }

    /// Where a window button sits in its titlebar view: 14 pt from the left, 20 pt apart, centered on the bar.
    nonisolated static func trafficLightOrigin(index: Int, buttonSize: NSSize, superviewHeight: CGFloat,
                                               barHeight: CGFloat = trafficLightBarHeight) -> NSPoint {
        let barTop = superviewHeight - barHeight
        return NSPoint(x: 14 + CGFloat(index) * 20, y: (barTop + (barHeight - buttonSize.height) / 2).rounded())
    }

    /// Keeps the window cleanly inside a visible screen (never half off-screen), preferring `preferredScreen`
    /// when summoning from another monitor or the screen with the largest overlap otherwise.
    nonisolated static func recovered(
        _ frame: NSRect,
        screens: [NSRect],
        minimum: NSSize = minimum,
        preferredScreen: NSRect? = nil
    ) -> NSRect {
        MiniBoxWindowLayout.recovered(frame, screens: screens, minimum: minimum, preferredScreen: preferredScreen)
    }
}

/// The main window. A key the place on screen routes never reaches the focused view; every other key goes on as before.
/// Local key monitors (a reading's own digit keys, the large viewer, the Radar's Esc order) run before this.
final class MainShellWindow: MiniBoxPlacedWindow {
    var routeKey: (@MainActor (NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, routeKey?(event) == true { return }
        super.sendEvent(event)
    }
}
