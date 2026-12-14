import AppKit
import Foundation
import MiniBoxCore
import SwiftUI

// MARK: - Pure, Deterministic Surface Geometry & Resize Math

public enum TickerResizeHandleKind: Sendable, Hashable {
    case leading
    case trailing
    case top
    case bottom
    case bottomLeading
    case bottomTrailing
}

public enum TickerSurfaceGeometry {
    /// Clamps any frame cleanly to the visible bounds of a target display while honoring the window's minimum and maximum size.
    public static func clampFrame(
        _ frame: NSRect,
        minSize: NSSize,
        maxSize: NSSize,
        in visible: NSRect,
        margin: CGFloat = 8
    ) -> NSRect {
        let maxW = min(maxSize.width, max(minSize.width, visible.width - margin * 2))
        let maxH = min(maxSize.height, max(minSize.height, visible.height - margin * 2))

        let width = min(max(frame.width, minSize.width), maxW)
        let height = min(max(frame.height, minSize.height), maxH)

        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - width - margin)
        let minY = visible.minY + margin
        let maxY = max(minY, visible.maxY - height - margin)

        let clampedX = min(max(frame.origin.x, minX), maxX)
        let clampedY = min(max(frame.origin.y, minY), maxY)
        return NSRect(
            x: round(clampedX),
            y: round(clampedY),
            width: round(width),
            height: round(height)
        )
    }

    /// Computes a smooth resized frame for any edge or corner handle without jumping or trapping against screen edges.
    /// `delta` is `(currentMouse.x - startMouse.x, currentMouse.y - startMouse.y)` in AppKit screen coordinates (+Y up).
    public static func resizedFrame(
        from startFrame: NSRect,
        handle: TickerResizeHandleKind,
        delta: CGSize,
        minSize: NSSize,
        maxSize: NSSize,
        in visible: NSRect,
        margin: CGFloat = 8
    ) -> NSRect {
        let allowedMaxW = min(maxSize.width, max(minSize.width, visible.width - margin * 2))
        let allowedMaxH = min(maxSize.height, max(minSize.height, visible.height - margin * 2))

        var newX = startFrame.origin.x
        var newWidth = startFrame.width
        var newY = startFrame.origin.y
        var newHeight = startFrame.height

        switch handle {
        case .leading, .bottomLeading:
            let proposedW = min(max(startFrame.width - delta.width, minSize.width), allowedMaxW)
            let proposedX = startFrame.maxX - proposedW
            if proposedX < visible.minX + margin {
                let clampedX = visible.minX + margin
                newX = clampedX
                newWidth = max(minSize.width, min(proposedW, visible.maxX - margin - clampedX))
            } else {
                newX = proposedX
                newWidth = proposedW
            }

        case .trailing, .bottomTrailing:
            let proposedW = min(max(startFrame.width + delta.width, minSize.width), allowedMaxW)
            if startFrame.origin.x + proposedW > visible.maxX - margin {
                let shiftedX = max(visible.minX + margin, visible.maxX - margin - proposedW)
                newX = shiftedX
                newWidth = max(minSize.width, min(proposedW, visible.maxX - margin - shiftedX))
            } else {
                newX = startFrame.origin.x
                newWidth = proposedW
            }

        case .top, .bottom:
            break
        }

        switch handle {
        case .top:
            let limit = min(allowedMaxH, visible.maxY - margin - startFrame.minY)
            newHeight = max(minSize.height, min(startFrame.height + delta.height, limit))
        case .bottom, .bottomLeading, .bottomTrailing:
            // AppKit Y increases upward, so dragging downward (delta.height < 0) grows height while anchoring top edge (maxY).
            let growth = -delta.height
            let proposedH = min(max(startFrame.height + growth, minSize.height), allowedMaxH)
            let proposedY = startFrame.maxY - proposedH
            if proposedY < visible.minY + margin {
                let clampedY = visible.minY + margin
                newY = clampedY
                newHeight = max(minSize.height, min(proposedH, visible.maxY - margin - clampedY))
            } else {
                newY = proposedY
                newHeight = proposedH
            }

        case .leading, .trailing:
            break
        }

        return NSRect(
            x: round(newX),
            y: round(newY),
            width: round(newWidth),
            height: round(newHeight)
        )
    }
}

// MARK: - Non-Blocking Multi-Edge & Corner Resize Handle (Zero Modal Loops, 120Hz Smooth)

internal struct TickerSurfaceResizeHandle: NSViewRepresentable {
    let handle: TickerResizeHandleKind
    let onBegin: () -> Void
    let onEnd: (NSRect) -> Void

    func makeNSView(context: Context) -> TickerSurfaceResizeNSView {
        let view = TickerSurfaceResizeNSView(handle: handle)
        view.onBegin = onBegin
        view.onEnd = onEnd
        return view
    }

    func updateNSView(_ nsView: TickerSurfaceResizeNSView, context: Context) {
        nsView.handle = handle
        nsView.onBegin = onBegin
        nsView.onEnd = onEnd
    }
}

internal final class TickerSurfaceResizeNSView: NSView, MiniBoxResizeHandleHitTarget {
    var handle: TickerResizeHandleKind
    var onBegin: (() -> Void)?
    var onEnd: ((NSRect) -> Void)?

    private var startMouse: NSPoint?
    private var startFrame: NSRect?
    private var activeVisibleFrame: NSRect?
    private var pushedCursor = false

    init(handle: TickerResizeHandleKind) {
        self.handle = handle
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var resizeCursor: NSCursor {
        switch handle {
        case .leading, .trailing:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .bottomTrailing:
            if #available(macOS 15.0, *) {
                return NSCursor.frameResize(position: .bottomRight, directions: .all)
            }
            return .resizeLeftRight
        case .bottomLeading:
            if #available(macOS 15.0, *) {
                return NSCursor.frameResize(position: .bottomLeft, directions: .all)
            }
            return .resizeLeftRight
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: resizeCursor)
    }

    override func mouseDown(with event: NSEvent) {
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

    override func mouseDragged(with event: NSEvent) {
        guard let window,
              let startMouse,
              let startFrame,
              let visible = activeVisibleFrame else { return }
        let current = MiniBoxWindowDrag.shared.pointer()
        let delta = CGSize(width: current.x - startMouse.x, height: current.y - startMouse.y)
        let nextFrame = TickerSurfaceGeometry.resizedFrame(
            from: startFrame,
            handle: handle,
            delta: delta,
            minSize: TickerHUDController.minSize,
            maxSize: TickerHUDController.maxSize,
            in: visible
        )
        if nextFrame != window.frame {
            window.setFrame(nextFrame, display: false, animate: false)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let finalFrame = window?.frame
        endSession()
        if let finalFrame {
            onEnd?(finalFrame)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            endSession()
        }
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
