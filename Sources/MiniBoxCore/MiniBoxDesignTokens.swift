import CoreGraphics
import SwiftUI

// The shared tokens of docs/DESIGN_SYSTEM.md. Pure values and math only: no app logic (R02).

public extension MiniBoxTheme {
    /// The color of each place of Veto (docs/STYLE_GUIDE.md §6). Text on these fills uses dark ink.
    enum PlaceAccent {
        /// Radar: AIs call you. #FF8A64.
        public static let radar = SRGB(r: 1, g: 0.54, b: 0.39)
        /// Chat and Estúdio: you ask. #BBAAFF.
        public static let chat = SRGB(r: 0.733, g: 0.667, b: 1)
        /// SnapShot and Replay. #74CBE8.
        public static let snapshot = SRGB(r: 0.45, g: 0.80, b: 0.91)
    }

    /// The springs and fades every view moves with. Pass nil instead when Reduce Motion is on.
    enum Motion {
        /// A place, a panel or a list settling into its new layout.
        public static let settle: Animation = .spring(response: 0.30, dampingFraction: 0.86)
        /// A small control that answers a click: a toggle, a selected pill.
        public static let pop: Animation = .spring(response: 0.24, dampingFraction: 0.78)
        /// Hover washes and focus rings.
        public static let hover: Animation = MiniBoxTheme.hoverAnimation
        /// Something that appears or leaves in place.
        public static let fade: Animation = .easeOut(duration: 0.14)
    }
}

/// Where a floating panel or popover goes and how big it may get. It hangs from the control that opened it,
/// never covers the whole window, and keeps a margin from every edge. A place, not a panel, may fill the window.
public enum MiniBoxFloatingPanelLayout {
    /// How the panel meets the control that opened it.
    public enum Attachment: Sendable, Equatable {
        /// The panel starts at the control's top-left corner, so a search field grows into the panel.
        case over
        /// The panel opens to the right of a small icon, top edges aligned.
        case beside
        /// The panel opens under the control.
        case below
    }

    public static let margin: CGFloat = 12
    public static let gap: CGFloat = 8
    public static let minWidth: CGFloat = 300
    /// A panel never takes more than this share of its window's width or height.
    public static let maxWidthFraction: CGFloat = 0.62
    public static let maxHeightFraction: CGFloat = 0.72

    /// The panel's origin, its width and the most height it may use. The panel itself is only as tall as its content.
    /// With no anchor it hangs from the top-left margin.
    public static func frame(anchor: CGRect?, in container: CGSize, preferredWidth: CGFloat,
                             attachment: Attachment = .over) -> CGRect {
        let room = max(0, container.width - 2 * margin)
        let width = min(room, max(min(minWidth, room), min(preferredWidth, container.width * maxWidthFraction)))
        let anchor = anchor ?? CGRect(x: margin, y: margin, width: 0, height: 0)
        var origin: CGPoint
        switch attachment {
        case .over: origin = anchor.origin
        case .beside: origin = CGPoint(x: anchor.maxX + gap, y: anchor.minY)
        case .below: origin = CGPoint(x: anchor.minX, y: anchor.maxY + gap)
        }
        origin.x = min(max(origin.x, margin), max(margin, container.width - margin - width))
        origin.y = min(max(origin.y, margin), max(margin, container.height - margin - minHeight))
        let height = max(0, min(container.height * maxHeightFraction, container.height - margin - origin.y))
        return CGRect(x: origin.x, y: origin.y, width: width, height: height)
    }

    /// The shortest panel worth opening: a field and two rows.
    public static let minHeight: CGFloat = 160
}
