import AppKit
import MiniBoxCore
import SwiftUI

/// The main window, a crystal glass shell: it opens where the user left it, and always on a screen that is there.
@MainActor
final class MainWindowController {
    nonisolated static let minimum = NSSize(width: 980, height: 640)
    private static let frameName = "MiniBoxHubWindowV2"

    let navigation: MainNavigation
    private let makeView: () -> AnyView
    private var window: NSWindow?
    private var lightObservers: [NSObjectProtocol] = []

    init(navigation: MainNavigation, makeView: @escaping () -> AnyView) {
        self.navigation = navigation
        self.makeView = makeView
    }

    func toggle() {
        if let window, window.isVisible, window.isKeyWindow, NSApp.isActive { window.orderOut(nil) } else { show() }
    }

    func show(_ place: MainPlace? = nil) {
        if let place { navigation.open(place) }
        let wasVisible = window?.isVisible == true
        let window = window ?? makeWindow()
        self.window = window
        let screens = NSScreen.screens.map(\.visibleFrame)
        let pointerScreen: NSRect? = {
            guard !wasVisible else { return nil }
            let pointer = NSEvent.mouseLocation
            return (NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main)?.visibleFrame
        }()
        let frame = Self.recovered(window.frame, screens: screens, preferredScreen: pointerScreen)
        if frame != window.frame { window.setFrame(frame, display: true) }
        window.showHere()
        let postShow = Self.recovered(window.frame, screens: screens)
        if postShow != window.frame { window.setFrame(postShow, display: true) }
        Self.centerTrafficLights(in: window)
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
        window.title = "Veto"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        // AppKit samples behind the clear host and draws the outer shadow around its non-opaque silhouette.
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.minSize = Self.minimum
        window.setFrameAutosaveName(Self.frameName)
        let host = NSHostingView(rootView: makeView())
        host.sizingOptions = []
        // Mask the AppKit blur as well as the SwiftUI content. AppKit owns the outer window shadow.
        host.wantsLayer = true
        host.layer?.cornerRadius = MiniBoxTheme.GlassShell.windowRadius
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        window.contentView = host
        MiniBoxWindowDragInstaller.install(on: window)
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
        guard !screens.isEmpty else { return frame }
        var size = NSSize(width: max(frame.width, minimum.width), height: max(frame.height, minimum.height))
        if let preferredScreen {
            if preferredScreen.contains(frame), size == frame.size {
                return frame
            }
            let inset = (preferredScreen.width > 1040 && preferredScreen.height > 700)
                ? preferredScreen.insetBy(dx: 16, dy: 16)
                : preferredScreen
            let fitSize = NSSize(width: min(size.width, inset.width), height: min(size.height, inset.height))
            if preferredScreen.intersects(frame) {
                let clampedX = min(max(frame.minX, inset.minX), inset.maxX - fitSize.width)
                let clampedY = min(max(frame.maxY - fitSize.height, inset.minY), inset.maxY - fitSize.height)
                return NSRect(x: clampedX.rounded(), y: clampedY.rounded(), width: fitSize.width.rounded(), height: fitSize.height.rounded())
            }
            let centeredX = (inset.midX - fitSize.width / 2).rounded()
            let centeredY = (inset.midY - fitSize.height / 2).rounded()
            return NSRect(x: centeredX, y: centeredY, width: fitSize.width.rounded(), height: fitSize.height.rounded())
        }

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
