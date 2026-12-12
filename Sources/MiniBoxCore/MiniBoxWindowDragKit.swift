import AppKit
import SwiftUI

@MainActor
public struct MiniBoxWindowDragPolicy {
    public static var `default`: Self { Self() }

    public var resizeInset: CGFloat
    public var shouldAllowDrag: (() -> Bool)?
    public var onBegin: (() -> Void)?
    public var onEnd: ((NSWindow) -> Void)?

    public init(
        resizeInset: CGFloat = 6,
        shouldAllowDrag: (() -> Bool)? = nil,
        onBegin: (() -> Void)? = nil,
        onEnd: ((NSWindow) -> Void)? = nil
    ) {
        self.resizeInset = resizeInset
        self.shouldAllowDrag = shouldAllowDrag
        self.onBegin = onBegin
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
            if current is NSControl || current is NSText || current is NSScroller ||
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
        guard let content = window.contentView else { return }
        let tracker = DragTracker.attached(to: window) ?? DragTracker(target: nil, action: nil)
        tracker.policy = policy
        tracker.delaysPrimaryMouseButtonEvents = false
        if tracker.view == nil { content.addGestureRecognizer(tracker) }
    }
}

/// Only remembers the original event. Immediately failing leaves gesture arbitration to SwiftUI
/// (including plain SwiftUI buttons that AppKit hit-tests as the hosting view itself).
/// The content view owns the tracker. There are no application-wide monitors to tear down.
private final class DragTracker: NSGestureRecognizer {
    var policy = MiniBoxWindowDragPolicy.default
    private var down: NSEvent?

    static func attached(to window: NSWindow) -> DragTracker? {
        window.contentView?.gestureRecognizers.first { $0 is DragTracker } as? DragTracker
    }

    override func mouseDown(with event: NSEvent) {
        down = event.clickCount == 1 ? event : nil
        state = .failed
    }

    func begin(in window: NSWindow) {
        guard let down, down.window === window else { return }
        self.down = nil
        // SwiftUI can replay a cancelled button's gesture to its parent on mouseUp.
        guard NSApp.currentEvent?.type != .leftMouseUp else { return }
        let point = down.locationInWindow
        guard let content = window.contentView else { return }
        let hit = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
        guard policy.allowsDrag(hit: hit, at: point, in: window) else { return }
        let grip = NSCursor.current == .openHand
        if grip { NSCursor.closedHand.push() }
        policy.onBegin?()
        window.performDrag(with: down)

        // WindowServer returns immediately and may consume mouseUp. Only clients with
        // end-of-drag work need a release check. Movement itself is entirely native.
        let onEnd = policy.onEnd
        guard grip || onEnd != nil else { return }
        Task { @MainActor [weak window] in
            while NSEvent.pressedMouseButtons & 1 != 0, window?.isVisible == true {
                try? await Task.sleep(for: .milliseconds(32))
            }
            if grip { NSCursor.pop() }
            if let window { onEnd?(window) }
        }
    }
}

@MainActor
private final class DragAnchor {
    weak var view: NSView?

    func begin() {
        guard let window = view?.window else { return }
        DragTracker.attached(to: window)?.begin(in: window)
    }
}

public struct MiniBoxWindowDragRegion: NSViewRepresentable {
    fileprivate var anchor: DragAnchor?
    public init() {}
    fileprivate init(anchor: DragAnchor) { self.anchor = anchor }

    public func makeNSView(context: Context) -> NSView {
        let view = RegionView()
        anchor?.view = view
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        anchor?.view = nsView
    }

    private final class RegionView: NSView {
        private var down: NSEvent?
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            down = event.clickCount == 1 ? event : nil
            super.mouseDown(with: event)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let down, let window, down.window === window,
                  hypot(event.locationInWindow.x - down.locationInWindow.x,
                        event.locationInWindow.y - down.locationInWindow.y) >= 3.5 else { return }
            self.down = nil
            if let tracker = DragTracker.attached(to: window) {
                tracker.begin(in: window)
            } else if MiniBoxWindowDragPolicy.default.allowsDrag(hit: self, at: down.locationInWindow, in: window) {
                window.performDrag(with: down)
            }
        }

        override func mouseUp(with event: NSEvent) {
            down = nil
            super.mouseUp(with: event)
        }
    }
}

private struct WindowDragHandle: ViewModifier {
    @State private var anchor = DragAnchor()
    let headerHeight: CGFloat?
    let zoomOnDoubleClick: Bool

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .background(MiniBoxWindowDragRegion(anchor: anchor))
            .gesture(DragGesture(minimumDistance: 3.5).onChanged { value in
                if let headerHeight, value.startLocation.y > headerHeight { return }
                anchor.begin()
            })
            .gesture(TapGesture(count: 2).onEnded { anchor.view?.window?.zoom(nil) },
                     including: zoomOnDoubleClick ? .all : .subviews)
    }
}

public extension View {
    func miniBoxWindowDragHandle(headerHeight: CGFloat? = nil, zoomOnDoubleClick: Bool = false) -> some View {
        modifier(WindowDragHandle(headerHeight: headerHeight, zoomOnDoubleClick: zoomOnDoubleClick))
    }
}

public struct MiniBoxWindowDragGrip: View {
    public init() {}

    public var body: some View {
        VStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 2) {
                    Circle().frame(width: 2, height: 2)
                    Circle().frame(width: 2, height: 2)
                }
            }
        }
        .foregroundStyle(.secondary)
        .frame(width: 15, height: 30)
        .miniBoxWindowDragHandle()
        .onHover { inside in
            if inside { NSCursor.openHand.set() } else { NSCursor.arrow.set() }
        }
        .help("Drag window")
    }
}
