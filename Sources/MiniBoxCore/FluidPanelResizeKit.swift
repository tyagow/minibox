import AppKit
import SwiftUI

/// Marker protocol recognized by `MiniBoxWindowDragKit` so borderless resize handles never initiate window drag.
public protocol MiniBoxResizeHandleHitTarget: AnyObject {}

/// All 8 resize edges & corners supported by Fluid panels.
public enum FluidResizeEdge: String, CaseIterable, Hashable, Sendable {
    case leading, trailing, top, bottom
    case topLeading, topTrailing, bottomLeading, bottomTrailing

    public static let horizontalOnly: [FluidResizeEdge] = [.leading, .trailing]
    public static let allEdgesAndCorners: [FluidResizeEdge] = allCases
}

/// Pure, deterministic resize frame math preserving the opposite anchor edge cleanly inside `visible`.
public enum FluidResizeGeometry {
    public static func resizedFrame(
        from start: CGRect,
        edge: FluidResizeEdge,
        delta: CGSize,
        minSize: CGSize,
        maxSize: CGSize,
        in visible: CGRect,
        margin: CGFloat = 10
    ) -> CGRect {
        let safe = visible.insetBy(dx: margin, dy: margin)
        let effMaxW = min(maxSize.width, max(minSize.width, safe.width))
        let effMaxH = min(maxSize.height, max(minSize.height, safe.height))

        var minX = start.minX
        var maxX = start.maxX
        var minY = start.minY
        var maxY = start.maxY

        switch edge {
        case .leading, .topLeading, .bottomLeading:
            let desiredMinX = start.minX + delta.width
            let clampedW = min(effMaxW, max(minSize.width, start.maxX - desiredMinX))
            minX = max(safe.minX, start.maxX - clampedW)
        case .trailing, .topTrailing, .bottomTrailing:
            let desiredMaxX = start.maxX + delta.width
            let clampedW = min(effMaxW, max(minSize.width, desiredMaxX - start.minX))
            maxX = min(safe.maxX, start.minX + clampedW)
        case .top, .bottom:
            break
        }

        switch edge {
        case .bottom, .bottomLeading, .bottomTrailing:
            let desiredMinY = start.minY + delta.height
            let clampedH = min(effMaxH, max(minSize.height, start.maxY - desiredMinY))
            minY = max(safe.minY, start.maxY - clampedH)
        case .top, .topLeading, .topTrailing:
            let desiredMaxY = start.maxY + delta.height
            let clampedH = min(effMaxH, max(minSize.height, desiredMaxY - start.minY))
            maxY = min(safe.maxY, start.minY + clampedH)
        case .leading, .trailing:
            break
        }

        let width = max(minSize.width, maxX - minX)
        let height = max(minSize.height, maxY - minY)
        return CGRect(x: minX.rounded(), y: minY.rounded(), width: width.rounded(), height: height.rounded())
    }
}

/// Non-blocking 120Hz AppKit resize handle for borderless `FluidPanel`s.
@MainActor
public struct FluidResizeHandle: NSViewRepresentable {
    public let edge: FluidResizeEdge
    public let minSize: CGSize
    public let maxSize: CGSize
    public let onBegin: () -> Void
    public let onResize: (CGRect) -> Void
    public let onEnd: (CGRect) -> Void
    public let onDoubleClickReset: (() -> Void)?

    public init(
        edge: FluidResizeEdge,
        minSize: CGSize,
        maxSize: CGSize,
        onBegin: @escaping () -> Void,
        onResize: @escaping (CGRect) -> Void,
        onEnd: @escaping (CGRect) -> Void,
        onDoubleClickReset: (() -> Void)? = nil
    ) {
        self.edge = edge
        self.minSize = minSize
        self.maxSize = maxSize
        self.onBegin = onBegin
        self.onResize = onResize
        self.onEnd = onEnd
        self.onDoubleClickReset = onDoubleClickReset
    }

    public func makeNSView(context: Context) -> FluidResizeHandleNSView {
        let view = FluidResizeHandleNSView(edge: edge, minSize: minSize, maxSize: maxSize)
        view.onBegin = onBegin
        view.onResize = onResize
        view.onEnd = onEnd
        view.onDoubleClickReset = onDoubleClickReset
        return view
    }

    public func updateNSView(_ nsView: FluidResizeHandleNSView, context: Context) {
        nsView.edge = edge
        nsView.minSize = minSize
        nsView.maxSize = maxSize
        nsView.onBegin = onBegin
        nsView.onResize = onResize
        nsView.onEnd = onEnd
        nsView.onDoubleClickReset = onDoubleClickReset
    }
}

@MainActor
public final class FluidResizeHandleNSView: NSView, MiniBoxResizeHandleHitTarget {
    var edge: FluidResizeEdge
    var minSize: CGSize
    var maxSize: CGSize
    var onBegin: (() -> Void)?
    var onResize: ((CGRect) -> Void)?
    var onEnd: ((CGRect) -> Void)?
    var onDoubleClickReset: (() -> Void)?

    private var startMouse: NSPoint?
    private var startFrame: NSRect?
    private var activeVisibleFrame: NSRect?
    private var pushedCursor = false

    init(edge: FluidResizeEdge, minSize: CGSize, maxSize: CGSize) {
        self.edge = edge
        self.minSize = minSize
        self.maxSize = maxSize
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var mouseDownCanMoveWindow: Bool { false }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var resizeCursor: NSCursor {
        switch edge {
        case .leading, .trailing:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .bottomTrailing:
            if #available(macOS 15.0, *) { return NSCursor.frameResize(position: .bottomRight, directions: .all) }
            return .resizeLeftRight
        case .bottomLeading:
            if #available(macOS 15.0, *) { return NSCursor.frameResize(position: .bottomLeft, directions: .all) }
            return .resizeLeftRight
        case .topTrailing:
            if #available(macOS 15.0, *) { return NSCursor.frameResize(position: .topRight, directions: .all) }
            return .resizeLeftRight
        case .topLeading:
            if #available(macOS 15.0, *) { return NSCursor.frameResize(position: .topLeft, directions: .all) }
            return .resizeLeftRight
        }
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: resizeCursor)
    }

    public override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let onDoubleClickReset {
            onDoubleClickReset()
            return
        }
        guard let window else { return }
        onBegin?()
        startMouse = MiniBoxWindowDrag.shared.pointer()
        startFrame = window.frame
        let screen = window.screen
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
        activeVisibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        if !pushedCursor {
            resizeCursor.push()
            pushedCursor = true
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let window, let startMouse, let startFrame, let visible = activeVisibleFrame else { return }
        let current = MiniBoxWindowDrag.shared.pointer()
        let delta = CGSize(width: current.x - startMouse.x, height: current.y - startMouse.y)
        let nextFrame = FluidResizeGeometry.resizedFrame(
            from: startFrame,
            edge: edge,
            delta: delta,
            minSize: minSize,
            maxSize: maxSize,
            in: visible
        )
        if nextFrame != window.frame {
            onResize?(nextFrame)
        }
    }

    public override func mouseUp(with event: NSEvent) {
        let finalFrame = window?.frame
        endSession()
        if let finalFrame {
            onEnd?(finalFrame)
        }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { endSession() }
        super.viewWillMove(toWindow: newWindow)
    }

    private func endSession() {
        if pushedCursor {
            NSCursor.pop()
            pushedCursor = false
        }
        startMouse = nil
        startFrame = nil
        activeVisibleFrame = nil
    }
}

/// Overlay chrome attaching resize handles + visible bottom-right diagonal grip to any Fluid panel.
public struct FluidResizeChromeModifier: ViewModifier {
    let edges: [FluidResizeEdge]
    let minSize: CGSize
    let maxSize: CGSize
    let showCornerGrip: Bool
    let onBegin: () -> Void
    let onResize: (CGRect) -> Void
    let onEnd: (CGRect) -> Void
    let onDoubleClickReset: (() -> Void)?

    @State private var gripHovered = false

    public func body(content: Content) -> some View {
        let edgeSet = Set(edges)
        let hasCorners = edgeSet.contains(.topLeading) || edgeSet.contains(.topTrailing)
            || edgeSet.contains(.bottomLeading) || edgeSet.contains(.bottomTrailing)
        let sideInset: CGFloat = hasCorners ? 22 : 4

        content
            .overlay(alignment: .bottomTrailing) {
                if showCornerGrip {
                    Path { path in
                        for step in [CGFloat(5), 9.5] {
                            path.move(to: CGPoint(x: 11 - step, y: 11))
                            path.addLine(to: CGPoint(x: 11, y: 11 - step))
                        }
                    }
                    .stroke(
                        Color(red: 154 / 255, green: 163 / 255, blue: 178 / 255).opacity(gripHovered ? 0.92 : 0.48),
                        style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
                    )
                    .frame(width: 11, height: 11)
                    .padding(5)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .leading) {
                if edgeSet.contains(.leading) {
                    edgeHandle(.leading).frame(width: 7).padding(.vertical, sideInset)
                }
            }
            .overlay(alignment: .trailing) {
                if edgeSet.contains(.trailing) {
                    edgeHandle(.trailing).frame(width: 7).padding(.vertical, sideInset)
                }
            }
            .overlay(alignment: .top) {
                if edgeSet.contains(.top) {
                    edgeHandle(.top).frame(height: 7).padding(.horizontal, 22)
                }
            }
            .overlay(alignment: .bottom) {
                if edgeSet.contains(.bottom) {
                    edgeHandle(.bottom).frame(height: 7).padding(.horizontal, 22)
                }
            }
            .overlay(alignment: .topLeading) {
                if edgeSet.contains(.topLeading) {
                    edgeHandle(.topLeading).frame(width: 20, height: 20)
                }
            }
            .overlay(alignment: .topTrailing) {
                if edgeSet.contains(.topTrailing) {
                    edgeHandle(.topTrailing).frame(width: 20, height: 20)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if edgeSet.contains(.bottomLeading) {
                    edgeHandle(.bottomLeading).frame(width: 20, height: 20)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if edgeSet.contains(.bottomTrailing) {
                    edgeHandle(.bottomTrailing)
                        .frame(width: 22, height: 22)
                        .onHover { hovering in gripHovered = hovering }
                }
            }
    }

    private func edgeHandle(_ edge: FluidResizeEdge) -> some View {
        FluidResizeHandle(
            edge: edge,
            minSize: minSize,
            maxSize: maxSize,
            onBegin: onBegin,
            onResize: onResize,
            onEnd: onEnd,
            onDoubleClickReset: edge == .bottomTrailing ? onDoubleClickReset : nil
        )
    }
}

public extension View {
    func fluidResizeHandles(
        edges: [FluidResizeEdge] = FluidResizeEdge.allEdgesAndCorners,
        minSize: CGSize,
        maxSize: CGSize = CGSize(width: 1200, height: 1000),
        showCornerGrip: Bool = true,
        onBegin: @escaping () -> Void,
        onResize: @escaping (CGRect) -> Void,
        onEnd: @escaping (CGRect) -> Void,
        onDoubleClickReset: (() -> Void)? = nil
    ) -> some View {
        modifier(FluidResizeChromeModifier(
            edges: edges,
            minSize: minSize,
            maxSize: maxSize,
            showCornerGrip: showCornerGrip,
            onBegin: onBegin,
            onResize: onResize,
            onEnd: onEnd,
            onDoubleClickReset: onDoubleClickReset
        ))
    }
}
