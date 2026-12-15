import AppKit
import SwiftUI

@MainActor
public struct MiniBoxWindowDragPolicy {
    public static var `default`: Self { Self() }

    public var resizeInset: CGFloat
    public var shouldAllowDrag: (() -> Bool)?
    public var onBegin: (() -> Void)?
    public var onMove: ((NSWindow) -> Void)?
    public var onEnd: ((NSWindow) -> Void)?

    public init(
        resizeInset: CGFloat = 6,
        shouldAllowDrag: (() -> Bool)? = nil,
        onBegin: (() -> Void)? = nil,
        onMove: ((NSWindow) -> Void)? = nil,
        onEnd: ((NSWindow) -> Void)? = nil
    ) {
        self.resizeInset = resizeInset
        self.shouldAllowDrag = shouldAllowDrag
        self.onBegin = onBegin
        self.onMove = onMove
        self.onEnd = onEnd
    }

    func allowsDrag(hit: NSView?, at point: NSPoint, in window: NSWindow) -> Bool {
        let inset = window.styleMask.contains(.resizable) ? resizeInset : 0
        let bounds = NSRect(origin: .zero, size: window.frame.size)
        guard bounds.insetBy(dx: inset, dy: inset).contains(point) else { return false }
        // A header may itself live inside a horizontal scroll view. Exclude its scrollers,
        // not the entire document hierarchy.
        let webView: AnyClass? = NSClassFromString("WKWebView")
        var view = hit
        while let current = view {
            if current is MiniBoxResizeHandleHitTarget || current is NSControl || current is NSText || current is NSScroller ||
                current is NSSplitView || (webView.map { current.isKind(of: $0) } == true) {
                return false
            }
            view = current.superview
        }
        return shouldAllowDrag?() ?? true
    }
}

@MainActor
public enum MiniBoxWindowDragInstaller {
    /// Install after assigning the content view. Native title bars retain their standard behavior.
    public static func install(on window: NSWindow, policy: MiniBoxWindowDragPolicy = .default) {
        window.isMovable = true
        window.isMovableByWindowBackground = false
        MiniBoxWindowDrag.shared.policies.setObject(PolicyBox(policy), forKey: window)
        MiniBoxWindowDrag.shared.start()
    }
}

private final class PolicyBox {
    let policy: MiniBoxWindowDragPolicy
    init(_ policy: MiniBoxWindowDragPolicy) { self.policy = policy }
}

/// Moves a window from its header, also when the press starts on a button. SwiftUI gives a press on a button only to that
/// button, so the movement is read here, before SwiftUI: 4 points of travel make it a move, and the button forgets the press.
@MainActor
public final class MiniBoxWindowDrag {
    public static let shared = MiniBoxWindowDrag()
    /// Tests move their own pointer.
    public var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    fileprivate let policies = NSMapTable<NSWindow, PolicyBox>.weakToStrongObjects()

    private struct Press {
        weak var window: NSWindow?
        let event: NSEvent
        let pointer: NSPoint
        let origin: NSPoint
        var isMoving = false
    }
    private var press: Press?
    private weak var resizeHandle: NSView?
    private var monitor: Any?

    func hasPolicy(_ window: NSWindow) -> Bool { policies.object(forKey: window) != nil }

    /// True while the user drags this window by its header. Placement never moves it then (R11).
    public func isMoving(_ window: NSWindow) -> Bool { press?.isMoving == true && press?.window === window }

    fileprivate func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { event in
            MainActor.assumeIsolated { self.handle(event) } ? nil : event
        }
    }

    /// Returns true when the event belongs to the movement and nobody else may see it.
    private func handle(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            press = nil
            resizeHandle = nil
            // A resizable panel otherwise swallows the outer pixels of our larger resize grips.
            if let panel = event.window as? NSPanel, policies.object(forKey: panel) != nil,
               let content = panel.contentView,
               let hit = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow),
               hit is MiniBoxResizeHandleHitTarget {
                resizeHandle = hit
                hit.mouseDown(with: event)
                return true
            }
            guard event.clickCount == 1, let window = event.window, policies.object(forKey: window) != nil,
                  allows(event.locationInWindow, in: window) else { return false }
            press = Press(window: window, event: event, pointer: pointer(), origin: window.frame.origin)
            return false
        case .leftMouseDragged:
            if let resizeHandle {
                resizeHandle.mouseDragged(with: event)
                return true
            }
            guard var press, let window = press.window else { return false }
            let now = pointer(), x = now.x - press.pointer.x, y = now.y - press.pointer.y
            if !press.isMoving {
                guard hypot(x, y) >= 4 else { return false }
                press.isMoving = true
                self.press = press
                forgetPress(press.event, in: window)
                policies.object(forKey: window)?.policy.onBegin?()
                guard window is NSPanel && !window.styleMask.contains(.titled) else {
                    // A normal window moves by the system, with its tiling and its spaces.
                    self.press = nil
                    window.performDrag(with: press.event)
                    return true
                }
                NSCursor.closedHand.push()
            }
            window.setFrameOrigin(NSPoint(x: press.origin.x + x, y: press.origin.y + y))
            policies.object(forKey: window)?.policy.onMove?(window)
            return true
        default:
            if let resizeHandle {
                self.resizeHandle = nil
                resizeHandle.mouseUp(with: event)
                return true
            }
            guard let press else { return false }
            self.press = nil
            guard press.isMoving, let window = press.window else { return false }
            NSCursor.pop()
            policies.object(forKey: window)?.policy.onEnd?(window)
            return true
        }
    }

    /// The button under the press sees the release far away, so it does nothing.
    private func forgetPress(_ event: NSEvent, in window: NSWindow) {
        guard let release = NSEvent.mouseEvent(
            with: .leftMouseUp, location: NSPoint(x: -10_000, y: -10_000), modifierFlags: [], timestamp: event.timestamp,
            windowNumber: window.windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: 1, pressure: 0
        ) else { return }
        window.sendEvent(release)
    }

    private func allows(_ point: NSPoint, in window: NSWindow) -> Bool {
        guard let content = window.contentView, isHandle(point, in: content) else { return false }
        let hit = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
        return policies.object(forKey: window)?.policy.allowsDrag(hit: hit, at: point, in: window) ?? false
    }

    private func isHandle(_ point: NSPoint, in view: NSView) -> Bool {
        guard !view.isHiddenOrHasHiddenAncestor else { return false }
        if let region = view as? RegionView, region.contains(point) { return true }
        return view.subviews.contains { isHandle(point, in: $0) }
    }
}

/// Marks the part of a window that moves it.
private final class RegionView: NSView {
    var headerHeight: CGFloat?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func contains(_ point: NSPoint) -> Bool {
        let point = convert(point, from: nil)
        guard bounds.contains(point) else { return false }
        return headerHeight.map { (isFlipped ? point.y : bounds.height - point.y) <= $0 } ?? true
    }
}

private struct DragRegion: NSViewRepresentable {
    let headerHeight: CGFloat?
    func makeNSView(context: Context) -> RegionView { RegionView() }
    func updateNSView(_ view: RegionView, context: Context) { view.headerHeight = headerHeight }
}

private struct WindowDragHandle: ViewModifier {
    @State private var window = WindowBox()
    let headerHeight: CGFloat?
    let zoomOnDoubleClick: Bool

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .background(DragRegion(headerHeight: headerHeight))
            .background { if zoomOnDoubleClick { WindowReader(box: window) } }
            .gesture(TapGesture(count: 2).onEnded { window.window?.zoom(nil) },
                     including: zoomOnDoubleClick ? .all : .subviews)
    }
}

@MainActor private final class WindowBox { weak var view: NSView?; var window: NSWindow? { view?.window } }

private struct WindowReader: NSViewRepresentable {
    let box: WindowBox
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { box.view = view }
}

public extension View {
    func miniBoxWindowDragHandle(headerHeight: CGFloat? = nil, zoomOnDoubleClick: Bool = false) -> some View {
        modifier(WindowDragHandle(headerHeight: headerHeight, zoomOnDoubleClick: zoomOnDoubleClick))
    }
}
