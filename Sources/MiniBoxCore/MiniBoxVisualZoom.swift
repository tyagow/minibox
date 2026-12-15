import AppKit
import Observation
import SwiftUI

/// The math of the large visual viewer: fit, zoom steps, pan limits and pin coordinates.
/// The content is centered in its container and moved by `pan`. Every coordinate is top-left, in points.
public enum MiniBoxVisualZoomMath {
    public static let minScale: CGFloat = 0.25
    public static let maxScale: CGFloat = 8
    /// The stops of ⌘+ and ⌘−. 1 is the mock's own viewport size ("100%").
    public static let steps: [CGFloat] = [0.25, 0.33, 0.5, 0.67, 0.75, 1, 1.25, 1.5, 2, 3, 4, 6, 8]

    public static func clamp(_ scale: CGFloat) -> CGFloat {
        guard scale.isFinite else { return 1 }
        return min(maxScale, max(minScale, scale))
    }

    /// The largest scale that shows all of `content` inside `container` with `padding` on every side.
    public static func fitScale(content: CGSize, in container: CGSize, padding: CGFloat = 24) -> CGFloat {
        guard content.width > 0, content.height > 0 else { return 1 }
        let width = max(1, container.width - 2 * padding), height = max(1, container.height - 2 * padding)
        return clamp(min(width / content.width, height / content.height))
    }

    /// A ⌘-scroll step as a pinch step: what every visual in the viewer zooms by for the same wheel move.
    public static func scrollMagnification(deltaY: CGFloat, precise: Bool) -> CGFloat {
        deltaY * (precise ? 0.01 : 0.1)
    }

    public static func zoomIn(from scale: CGFloat) -> CGFloat {
        steps.first { $0 > scale * 1.001 } ?? maxScale
    }

    public static func zoomOut(from scale: CGFloat) -> CGFloat {
        steps.last { $0 < scale * 0.999 } ?? minScale
    }

    /// How far the content may move on each side: half of what overflows the container, never less than 0.
    public static func panLimit(content: CGSize, scale: CGFloat, container: CGSize) -> CGSize {
        CGSize(width: max(0, (content.width * scale - container.width) / 2),
               height: max(0, (content.height * scale - container.height) / 2))
    }

    /// Keeps an edge of the content from leaving its side of the container; content smaller than the container stays centered.
    public static func clampPan(_ pan: CGSize, content: CGSize, scale: CGFloat, container: CGSize) -> CGSize {
        let limit = panLimit(content: content, scale: scale, container: container)
        return CGSize(width: min(limit.width, max(-limit.width, pan.width)),
                      height: min(limit.height, max(-limit.height, pan.height)))
    }

    /// Where the content's top-left corner sits in the container.
    public static func origin(content: CGSize, scale: CGFloat, pan: CGSize, container: CGSize) -> CGPoint {
        CGPoint(x: (container.width - content.width * scale) / 2 + pan.width,
                y: (container.height - content.height * scale) / 2 + pan.height)
    }

    /// A container point as a fraction (0…1) of the content. Nil outside the content.
    public static func normalized(_ point: CGPoint, content: CGSize, scale: CGFloat, pan: CGSize, container: CGSize) -> CGPoint? {
        let size = CGSize(width: content.width * scale, height: content.height * scale)
        guard size.width > 0, size.height > 0 else { return nil }
        let o = origin(content: content, scale: scale, pan: pan, container: container)
        let x = (point.x - o.x) / size.width, y = (point.y - o.y) / size.height
        guard (0...1).contains(x), (0...1).contains(y) else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// The container point that shows a fraction (0…1) of the content.
    public static func containerPoint(normalized: CGPoint, content: CGSize, scale: CGFloat, pan: CGSize, container: CGSize) -> CGPoint {
        let o = origin(content: content, scale: scale, pan: pan, container: container)
        return CGPoint(x: o.x + normalized.x * content.width * scale, y: o.y + normalized.y * content.height * scale)
    }

    /// Changes the scale while the content point under `anchor` stays under it. Returns the clamped scale and pan.
    public static func zoom(to newScale: CGFloat, from oldScale: CGFloat, pan: CGSize, anchor: CGPoint,
                            content: CGSize, container: CGSize) -> (scale: CGFloat, pan: CGSize) {
        let target = clamp(newScale)
        guard oldScale > 0 else { return (target, .zero) }
        let center = CGPoint(x: container.width / 2, y: container.height / 2)
        // The content point under the anchor, measured from the content center, in content units.
        let ux = (anchor.x - center.x - pan.width) / oldScale
        let uy = (anchor.y - center.y - pan.height) / oldScale
        let moved = CGSize(width: anchor.x - center.x - ux * target, height: anchor.y - center.y - uy * target)
        return (target, clampPan(moved, content: content, scale: target, container: container))
    }
}

/// What a key does in the large viewer.
public enum MiniBoxVisualViewerCommand: Equatable, Sendable {
    case close, zoomIn, zoomOut, fit, previousVariant, nextVariant
    case variant(Int)
}

public enum MiniBoxVisualViewerKeys {
    /// Esc closes; ⌘+ / ⌘= zoom in; ⌘− zooms out; ⌘0 fits; ← → step through the options; A–D pick one.
    public static func command(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) -> MiniBoxVisualViewerCommand? {
        let mods = modifiers.intersection([.command, .option, .control, .shift])
        let key = characters?.lowercased() ?? ""
        if keyCode == 53 { return .close }
        if mods.contains(.command), !mods.contains(.option), !mods.contains(.control) {
            if ["+", "="].contains(key) || keyCode == 24 || keyCode == 69 { return .zoomIn }
            if ["-", "−", "_"].contains(key) || keyCode == 27 || keyCode == 78 { return .zoomOut }
            if key == "0" || keyCode == 29 || keyCode == 82 { return .fit }
            return nil
        }
        guard mods.isEmpty else { return nil }
        if keyCode == 123 { return .previousVariant }
        if keyCode == 124 { return .nextVariant }
        if let index = ["a", "b", "c", "d"].firstIndex(of: key) { return .variant(index) }
        return nil
    }
}

/// The live zoom and pan of one large viewer. `scale == nil` means "fit to the screen".
@MainActor @Observable
public final class MiniBoxVisualZoomModel {
    public var scale: CGFloat?
    public var pan: CGSize = .zero
    /// The size of the area that shows the content, and of the content at 100%.
    public var container: CGSize = .zero
    public var content: CGSize = .zero
    /// The workspace in the window's SwiftUI coordinates (top-left), so AppKit events can find it.
    public var workspaceFrame: CGRect = .zero
    /// True while a drag pans the content, and for a moment after, so the release never drops a pin.
    public private(set) var isPanning = false
    @ObservationIgnored private var panStart: CGSize?
    @ObservationIgnored private var panEnded = Date.distantPast

    /// The most the fit may grow the content (a small picture stops at 2 points per pixel). Nil: up to 800%.
    @ObservationIgnored public var maxFitScale: CGFloat?

    public init(scale: CGFloat? = nil) { self.scale = scale }

    public var fitScale: CGFloat {
        let fit = MiniBoxVisualZoomMath.fitScale(content: content, in: container)
        return maxFitScale.map { min(fit, $0) } ?? fit
    }
    public var effectiveScale: CGFloat { scale ?? fitScale }
    public var isFit: Bool { scale == nil }
    public var percentLabel: String { "\(Int((effectiveScale * 100).rounded()))%" }
    public var canZoomIn: Bool { effectiveScale < MiniBoxVisualZoomMath.maxScale - 0.001 }
    public var canZoomOut: Bool { effectiveScale > MiniBoxVisualZoomMath.minScale + 0.001 }

    private var center: CGPoint { CGPoint(x: container.width / 2, y: container.height / 2) }

    public func set(_ newScale: CGFloat, anchor: CGPoint? = nil) {
        let result = MiniBoxVisualZoomMath.zoom(to: newScale, from: effectiveScale, pan: pan, anchor: anchor ?? center,
                                                content: content, container: container)
        scale = result.scale
        pan = result.pan
    }

    public func zoomIn(anchor: CGPoint? = nil) { set(MiniBoxVisualZoomMath.zoomIn(from: effectiveScale), anchor: anchor) }
    public func zoomOut(anchor: CGPoint? = nil) { set(MiniBoxVisualZoomMath.zoomOut(from: effectiveScale), anchor: anchor) }

    public func fit() {
        scale = nil
        pan = .zero
    }

    /// Double click: 100% at the point clicked, or back to fit.
    public func toggleActualSize(anchor: CGPoint? = nil) {
        if scale == nil || abs(effectiveScale - 1) > 0.001 { set(1, anchor: anchor) } else { fit() }
    }

    /// A trackpad pinch step: `magnification` is the event's own value (0.1 = 10% larger).
    public func magnify(by magnification: CGFloat, anchor: CGPoint? = nil) {
        set(effectiveScale * (1 + magnification), anchor: anchor)
    }

    /// A scroll wheel or two-finger move pans the content.
    public func scroll(dx: CGFloat, dy: CGFloat) {
        pan = MiniBoxVisualZoomMath.clampPan(CGSize(width: pan.width + dx, height: pan.height + dy),
                                             content: content, scale: effectiveScale, container: container)
    }

    public func dragChanged(_ translation: CGSize) {
        let start = panStart ?? pan
        panStart = start
        isPanning = true
        pan = MiniBoxVisualZoomMath.clampPan(CGSize(width: start.width + translation.width, height: start.height + translation.height),
                                             content: content, scale: effectiveScale, container: container)
    }

    public func dragEnded() {
        panStart = nil
        isPanning = false
        panEnded = Date()
    }

    /// A click that ends a drag is not a click on the content.
    public var suppressesTap: Bool { isPanning || Date().timeIntervalSince(panEnded) < 0.25 }

    /// Keeps the pan valid after the window or the content changed size.
    public func layout(container newContainer: CGSize, content newContent: CGSize) {
        container = newContainer
        content = newContent
        pan = MiniBoxVisualZoomMath.clampPan(pan, content: content, scale: effectiveScale, container: container)
    }
}
