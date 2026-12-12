import AppKit
import Foundation
import MiniBoxCore
import SwiftUI

// MARK: - Unified Extensible View Surface Capabilities (Single Source of Truth)

/// Declarative geometry & interaction capabilities for every Ticker HUD visualization mode.
/// Adding a new view mode only requires adding one spec entry here — drag, multi-edge resize,
/// multi-monitor clamping, and independent frame persistence all work automatically.
public struct TickerHUDViewSpec: Sendable, Equatable {
    public let mode: TickerHUDViewMode
    public let minSize: NSSize
    public let maxSize: NSSize
    public let defaultSize: NSSize
    public let allowsHorizontalResize: Bool
    public let allowsVerticalResize: Bool
    public let isSpatialIslandSurface: Bool
    public let allowsSmartPanelDrag: Bool

    public static func spec(for mode: TickerHUDViewMode, stripBarHeight: CGFloat = 32) -> TickerHUDViewSpec {
        switch mode {
        case .strip:
            return TickerHUDViewSpec(
                mode: .strip,
                minSize: NSSize(width: 380, height: stripBarHeight),
                maxSize: NSSize(width: 4000, height: stripBarHeight),
                defaultSize: NSSize(width: 960, height: stripBarHeight),
                allowsHorizontalResize: true,
                allowsVerticalResize: false,
                isSpatialIslandSurface: false,
                allowsSmartPanelDrag: true
            )
        case .inboxStack:
            return TickerHUDViewSpec(
                mode: .inboxStack,
                minSize: NSSize(width: 360, height: 260),
                maxSize: NSSize(width: 820, height: 920),
                defaultSize: NSSize(width: 432, height: 540),
                allowsHorizontalResize: true,
                allowsVerticalResize: true,
                isSpatialIslandSurface: true,
                allowsSmartPanelDrag: false
            )
        case .board:
            return TickerHUDViewSpec(
                mode: .board,
                minSize: NSSize(width: 460, height: 280),
                maxSize: NSSize(width: 1680, height: 980),
                defaultSize: NSSize(width: 920, height: 540),
                allowsHorizontalResize: true,
                allowsVerticalResize: true,
                isSpatialIslandSurface: true,
                allowsSmartPanelDrag: false
            )
        case .focus:
            return TickerHUDViewSpec(
                mode: .focus,
                minSize: NSSize(width: 380, height: 260),
                maxSize: NSSize(width: 780, height: 760),
                defaultSize: NSSize(width: 560, height: 720),
                allowsHorizontalResize: true,
                allowsVerticalResize: true,
                isSpatialIslandSurface: true,
                allowsSmartPanelDrag: false
            )
        case .calmPill:
            return TickerHUDViewSpec(
                mode: .calmPill,
                minSize: NSSize(width: 456, height: 40),
                maxSize: NSSize(width: 456, height: 40),
                defaultSize: NSSize(width: 456, height: 40),
                allowsHorizontalResize: false,
                allowsVerticalResize: false,
                isSpatialIslandSurface: false,
                allowsSmartPanelDrag: true
            )
        }
    }
}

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
    /// Clamps any frame cleanly to the visible bounds of a target display while honoring the view's min/max spec.
    public static func clampFrame(
        _ frame: NSRect,
        spec: TickerHUDViewSpec,
        in visible: NSRect,
        margin: CGFloat = 8
    ) -> NSRect {
        let maxW = min(spec.maxSize.width, max(spec.minSize.width, visible.width - margin * 2))
        let maxH = min(spec.maxSize.height, max(spec.minSize.height, visible.height - margin * 2))

        let width = spec.allowsHorizontalResize
            ? min(max(frame.width, spec.minSize.width), maxW)
            : min(spec.defaultSize.width, max(visible.width - margin * 2, 120))
        let height = spec.allowsVerticalResize
            ? min(max(frame.height, spec.minSize.height), maxH)
            : min(spec.defaultSize.height, max(visible.height - margin * 2, 24))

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
        spec: TickerHUDViewSpec,
        in visible: NSRect,
        margin: CGFloat = 8
    ) -> NSRect {
        let allowedMaxW = min(spec.maxSize.width, max(spec.minSize.width, visible.width - margin * 2))
        let allowedMaxH = min(spec.maxSize.height, max(spec.minSize.height, visible.height - margin * 2))

        var newX = startFrame.origin.x
        var newWidth = startFrame.width
        var newY = startFrame.origin.y
        var newHeight = startFrame.height

        if spec.allowsHorizontalResize {
            switch handle {
            case .leading, .bottomLeading:
                let proposedW = min(max(startFrame.width - delta.width, spec.minSize.width), allowedMaxW)
                let proposedX = startFrame.maxX - proposedW
                if proposedX < visible.minX + margin {
                    let clampedX = visible.minX + margin
                    newX = clampedX
                    newWidth = max(spec.minSize.width, min(proposedW, visible.maxX - margin - clampedX))
                } else {
                    newX = proposedX
                    newWidth = proposedW
                }

            case .trailing, .bottomTrailing:
                let proposedW = min(max(startFrame.width + delta.width, spec.minSize.width), allowedMaxW)
                if startFrame.origin.x + proposedW > visible.maxX - margin {
                    let shiftedX = max(visible.minX + margin, visible.maxX - margin - proposedW)
                    newX = shiftedX
                    newWidth = max(spec.minSize.width, min(proposedW, visible.maxX - margin - shiftedX))
                } else {
                    newX = startFrame.origin.x
                    newWidth = proposedW
                }

            case .top, .bottom:
                break
            }
        }

        if spec.allowsVerticalResize {
            switch handle {
            case .top:
                let limit = min(allowedMaxH, visible.maxY - margin - startFrame.minY)
                newHeight = max(spec.minSize.height, min(startFrame.height + delta.height, limit))
            case .bottom, .bottomLeading, .bottomTrailing:
                // AppKit Y increases upward, so dragging downward (delta.height < 0) grows height while anchoring top edge (maxY).
                let growth = -delta.height
                let proposedH = min(max(startFrame.height + growth, spec.minSize.height), allowedMaxH)
                let proposedY = startFrame.maxY - proposedH
                if proposedY < visible.minY + margin {
                    let clampedY = visible.minY + margin
                    newY = clampedY
                    newHeight = max(spec.minSize.height, min(proposedH, visible.maxY - margin - clampedY))
                } else {
                    newY = proposedY
                    newHeight = proposedH
                }

            case .leading, .trailing:
                break
            }
        }

        return NSRect(
            x: round(newX),
            y: round(newY),
            width: round(newWidth),
            height: round(newHeight)
        )
    }

    /// Evaluates whether a Strip dragged from a docked edge should remain docked or detach into Free Float.
    /// Any deliberate horizontal move (>= 18pt) OR vertical pull (>= 14pt) immediately detaches into Free Float.
    public static func shouldStripRemainDocked(
        position: TickerPosition,
        startFrame: NSRect?,
        droppedFrame: NSRect,
        in visible: NSRect
    ) -> Bool {
        guard position == .top || position == .bottom else { return false }
        if let startFrame {
            let movedHorizontally = abs(droppedFrame.origin.x - startFrame.origin.x) >= 18
            let movedVertically = abs(droppedFrame.origin.y - startFrame.origin.y) >= 14
            if movedHorizontally || movedVertically {
                return false
            }
        }
        let snapBand: CGFloat = 10
        switch position {
        case .top:
            return droppedFrame.maxY >= visible.maxY - snapBand
        case .bottom:
            return droppedFrame.minY <= visible.minY + snapBand
        case .floating:
            return false
        }
    }
}

// MARK: - Extensible Dynamic Board Columns (User-Configurable, Reorderable, Detachable)

public enum TickerBoardColumnFilter: Codable, Equatable, Hashable, Sendable {
    case pendingActions
    case alerts
    case feed
    case all
    case channel(String)

    public var defaultTitle: String {
        switch self {
        case .pendingActions: return "Ações & Decisões"
        case .alerts: return "Alertas & Incidentes"
        case .feed: return "Feed & Canais"
        case .all: return "Tudo"
        case .channel(let ch): return "#\(ch)"
        }
    }

    public var defaultSymbol: String {
        switch self {
        case .pendingActions: return "bolt.fill"
        case .alerts: return "exclamationmark.triangle.fill"
        case .feed: return "dot.radiowaves.left.and.right"
        case .all: return "tray.full.fill"
        case .channel: return "number"
        }
    }

    public var emptyMessage: String {
        switch self {
        case .pendingActions: return "Nenhuma decisão pendente"
        case .alerts: return "Sem alertas críticos"
        case .feed: return "Feed silencioso"
        case .all: return "Nenhum item ativo"
        case .channel(let ch): return "Sem itens em #\(ch)"
        }
    }

    public func matches(_ item: TickerItem) -> Bool {
        switch self {
        case .pendingActions:
            return item.hasPendingInteraction
        case .alerts:
            return !item.hasPendingInteraction && (item.priority == .breaking || item.priority == .urgent)
        case .feed:
            return !item.hasPendingInteraction && item.priority != .breaking && item.priority != .urgent
        case .all:
            return true
        case .channel(let ch):
            return item.channel.caseInsensitiveCompare(ch) == .orderedSame
        }
    }
}

public struct TickerBoardColumnSpec: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var filter: TickerBoardColumnFilter
    public var isVisible: Bool

    public init(
        id: UUID = UUID(),
        title: String? = nil,
        filter: TickerBoardColumnFilter,
        isVisible: Bool = true
    ) {
        self.id = id
        self.title = title ?? filter.defaultTitle
        self.filter = filter
        self.isVisible = isVisible
    }

    public static var defaultColumns: [TickerBoardColumnSpec] {
        [
            TickerBoardColumnSpec(
                id: UUID(uuidString: "11111111-1111-4111-8111-111111111101")!,
                filter: .pendingActions,
                isVisible: true
            ),
            TickerBoardColumnSpec(
                id: UUID(uuidString: "11111111-1111-4111-8111-111111111102")!,
                filter: .alerts,
                isVisible: true
            ),
            TickerBoardColumnSpec(
                id: UUID(uuidString: "11111111-1111-4111-8111-111111111103")!,
                filter: .feed,
                isVisible: true
            )
        ]
    }
}

// MARK: - Non-Blocking Multi-Edge & Corner Resize Handle (Zero Modal Loops, 120Hz Smooth)

internal struct TickerSurfaceResizeHandle: NSViewRepresentable {
    let handle: TickerResizeHandleKind
    let spec: TickerHUDViewSpec
    let onBegin: () -> Void
    let onEnd: (NSRect) -> Void

    func makeNSView(context: Context) -> TickerSurfaceResizeNSView {
        let view = TickerSurfaceResizeNSView(handle: handle, spec: spec)
        view.onBegin = onBegin
        view.onEnd = onEnd
        return view
    }

    func updateNSView(_ nsView: TickerSurfaceResizeNSView, context: Context) {
        nsView.handle = handle
        nsView.spec = spec
        nsView.onBegin = onBegin
        nsView.onEnd = onEnd
    }
}

internal final class TickerSurfaceResizeNSView: NSView {
    var handle: TickerResizeHandleKind
    var spec: TickerHUDViewSpec
    var onBegin: (() -> Void)?
    var onEnd: ((NSRect) -> Void)?

    private var startMouse: NSPoint?
    private var startFrame: NSRect?
    private var activeVisibleFrame: NSRect?
    private var pushedCursor = false

    init(handle: TickerResizeHandleKind, spec: TickerHUDViewSpec) {
        self.handle = handle
        self.spec = spec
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
        startMouse = NSEvent.mouseLocation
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
        let current = NSEvent.mouseLocation
        let delta = CGSize(width: current.x - startMouse.x, height: current.y - startMouse.y)
        let nextFrame = TickerSurfaceGeometry.resizedFrame(
            from: startFrame,
            handle: handle,
            delta: delta,
            spec: spec,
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
