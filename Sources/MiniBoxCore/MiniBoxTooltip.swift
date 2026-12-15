import AppKit
import OSLog
import SwiftUI

public extension View {
    /// Apply to the sized control, outside its label. Use .bottom in headers and .trailing in left rails.
    func miniBoxIconLabel(name: String, shortcut: String? = nil, side: Edge = .top) -> some View {
        let tip = [name, shortcut].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return accessibilityLabel(Text(verbatim: name)).miniBoxTooltip(tip, side: side)
    }

    /// A tooltip outside the SwiftUI clip hierarchy, including on nonactivating capture panels.
    func miniBoxTooltip(_ text: String, edge: VerticalEdge = .top) -> some View {
        modifier(TooltipModifier(text: text, side: edge == .top ? .top : .bottom))
    }

    /// For controls in a vertical rail: `.trailing` puts the tip beside the icon, never on top of its neighbours.
    func miniBoxTooltip(_ text: String, side: Edge) -> some View {
        modifier(TooltipModifier(text: text, side: side))
    }
}

// Only mount AppKit for the current target. Idle buttons stay pure SwiftUI, including in ImageRenderer.
private struct TooltipModifier: ViewModifier {
    let text: String
    let side: Edge
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background {
                if hovering { TooltipAnchor(text: text, side: side).allowsHitTesting(false) }
            }
            .onHover { hovering = $0 }
            .onDisappear { hovering = false }
    }
}

enum MiniBoxTooltipPlacement {
    /// The control the tip belongs to, in screen coordinates. Never `visibleRect`: inside SwiftUI hosting it
    /// reported the whole scroll area (a 32×32 button with a 1024×767 visible rect), which put every tip in the
    /// middle of the window. Take the first candidate that holds the pointer and is not much larger than the
    /// control; when none does, anchor on the pointer itself so a tip can never land far from what was hovered.
    static func anchor(candidates: [CGRect], control: CGSize, mouse: CGPoint) -> CGRect {
        let limit = CGSize(width: max(control.width, 1) * 1.5 + 8, height: max(control.height, 1) * 1.5 + 8)
        let fits = candidates.first { rect in
            rect.width >= 1 && rect.height >= 1 && rect.width <= limit.width && rect.height <= limit.height &&
                rect.insetBy(dx: -6, dy: -6).contains(mouse)
        }
        return fits ?? CGRect(x: mouse.x - 10, y: mouse.y - 10, width: 20, height: 20)
    }

    /// AppKit screen coordinates. Prefer the requested edge, then the opposite, then a free side.
    static func origin(anchor: CGRect, size: CGSize, visible: CGRect, edge: VerticalEdge = .top) -> CGPoint {
        origin(anchor: anchor, size: size, visible: visible, side: edge == .top ? .top : .bottom)
    }

    /// The requested side first, then its opposite, then the other two.
    static func origin(anchor: CGRect, size: CGSize, visible: CGRect, side: Edge) -> CGPoint {
        let gap: CGFloat = 8
        let x = anchor.midX - size.width / 2
        let y = anchor.midY - size.height / 2
        let above = CGPoint(x: x, y: anchor.maxY + gap)
        let below = CGPoint(x: x, y: anchor.minY - gap - size.height)
        let right = CGPoint(x: anchor.maxX + gap, y: y)
        let left = CGPoint(x: anchor.minX - gap - size.width, y: y)
        let candidates: [CGPoint] = switch side {
        case .top: [above, below, right, left]
        case .bottom: [below, above, right, left]
        case .trailing: [right, left, above, below]
        case .leading: [left, right, above, below]
        }
        let frames = candidates.map { FluidSpatialLayout.clamp(CGRect(origin: $0, size: size), to: visible, margin: 6) }
        // clamp rounds to whole points. Flip sides if it would squeeze the gap beyond rounding.
        let clearance = anchor.insetBy(dx: 0.5 - gap, dy: 0.5 - gap)
        return (frames.first { !$0.intersects(clearance) } ?? frames[0]).origin
    }
}

struct MiniBoxTooltipPill: View {
    @Environment(\.miniboxScale) private var metrics
    let text: String
    let maxWidth: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        let token = MiniBoxTheme.actionToken(for: .secondary)
        let font = NSFont.systemFont(ofSize: 11.5 * metrics.text, weight: .medium)
        let natural = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        let width = min(maxWidth, natural + 2 * metrics.space(10) + 2)
        Text(verbatim: text)
            .font(Font(font))
            .foregroundStyle(token.foregroundColor)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, metrics.space(10))
            .padding(.vertical, metrics.space(6))
            .frame(width: width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(token.backgroundColor.opacity(0.97), in: shape)
            .overlay(shape.strokeBorder(token.borderColor))
    }
}

private struct TooltipAnchor: NSViewRepresentable {
    @Environment(\.miniboxScale) var metrics
    let text: String
    let side: Edge

    func makeNSView(context: Context) -> TooltipView { TooltipView() }

    func updateNSView(_ view: TooltipView, context: Context) {
        if !view.text.isEmpty && (view.text != text || view.metrics != metrics) { view.dismiss() }
        view.text = text
        view.side = side
        view.metrics = metrics
    }

    static func dismantleNSView(_ view: TooltipView, coordinator: ()) { view.dismiss() }
}

private final class TooltipView: NSView {
    private static weak var active: TooltipView?
    private static let dismissalEvents = [
        NSWindow.willMoveNotification, NSWindow.didMoveNotification, NSWindow.didResizeNotification,
        NSWindow.willCloseNotification, NSWindow.didChangeScreenNotification, NSWindow.didMiniaturizeNotification,
        NSWindow.didResignKeyNotification, NSWindow.didChangeOcclusionStateNotification
    ]
    private var delay: Task<Void, Never>?
    private var panel: NSPanel?
    private var monitor: Any?
    var text = ""
    var side: Edge = .top
    var metrics = MiniBoxScaleMetrics()

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidHide() { super.viewDidHide(); dismiss() }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        dismiss()
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, Self.active !== self else { return }
        Self.active?.dismiss()
        Self.active = self
        for name in Self.dismissalEvents {
            NotificationCenter.default.addObserver(self, selector: #selector(cancel), name: name, object: window)
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            self?.dismiss()
            return event
        }
        delay = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            self?.show()
        }
    }

    @objc private func cancel(_ notification: Notification) { dismiss() }

    func dismiss() {
        guard Self.active === self else { return }
        Self.active = nil
        delay?.cancel()
        delay = nil
        for name in Self.dismissalEvents {
            NotificationCenter.default.removeObserver(self, name: name, object: window)
        }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let panel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            self.panel = nil
        }
    }

    private func show() {
        let mouse = NSEvent.mouseLocation
        guard !text.isEmpty, let window, window.isVisible, !isHiddenOrHasHiddenAncestor,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? window.screen
        else { return dismiss() }

        let visible = screen.visibleFrame
        var candidates = [window.convertToScreen(convert(bounds, to: nil))]
        if let superview { candidates.append(window.convertToScreen(superview.convert(frame, to: nil))) }
        let anchor = MiniBoxTooltipPlacement.anchor(candidates: candidates, control: frame.size, mouse: mouse)
        let pill = MiniBoxTooltipPill(text: text, maxWidth: min(360 * metrics.text, visible.width - 12))
        let host = NSHostingView(rootView: pill.environment(\.miniboxScale, metrics))
        let size = host.fittingSize
        let origin = MiniBoxTooltipPlacement.origin(anchor: anchor, size: size, visible: visible, side: side)
        // Geometry only, never the tooltip text: it can quote a private card.
        Logger(subsystem: "com.tiago.minibox", category: "tooltip").notice(
            "tip anchor=\(NSStringFromRect(anchor), privacy: .public) mouse=\(NSStringFromPoint(mouse), privacy: .public) origin=\(NSStringFromPoint(origin), privacy: .public) size=\(NSStringFromSize(size), privacy: .public) window=\(NSStringFromRect(window.frame), privacy: .public) view=\(NSStringFromRect(self.frame), privacy: .public) visible=\(NSStringFromRect(self.visibleRect), privacy: .public) candidates=\(candidates.map(NSStringFromRect).joined(separator: "|"), privacy: .public)")
        // minibox-audit:ignore APPKIT-004 -- click-through tooltip
        let tip = NSPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        tip.isOpaque = false
        tip.backgroundColor = .clear
        tip.ignoresMouseEvents = true
        tip.hasShadow = true
        tip.hidesOnDeactivate = false
        tip.level = window.level
        tip.animationBehavior = .none
        tip.contentView = host
        tip.alphaValue = 0
        panel = tip
        window.addChildWindow(tip, ordered: .above)
        tip.orderFrontRegardless() // shows over an inactive app without taking keys
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.12
            tip.animator().alphaValue = 1
        }
    }
}
