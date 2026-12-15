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

    /// The keyboard focus ring of every drawn control (`MiniBoxScaledControls.swift`, `.miniBoxFocusRing`).
    ///
    /// - `ring` is a pale sky blue, #8DC8FF. It keeps at least 3:1 (WCAG 2.4.11 and 1.4.11) against every glass and solid
    ///   surface a control sits on (`backgrounds`): 6.2:1 on the lightest one, the Radar pane top #2A3A6A. The system accent
    ///   is not used: its default blue #007AFF gives 2.8:1 on that pane.
    /// - `halo` is a 1 pt dark line just outside the ring (Obsidian dark ink, 10.8:1 against the ring), so the ring still
    ///   reads where clear glass shows a white desktop.
    /// - The ring stands `gap` off the control's edge and is `width` thick; both grow with `metrics.text`.
    enum Focus {
        public static let ringSRGB = SRGB(r: 0.553, g: 0.784, b: 1.0)
        public static let ring = ringSRGB.color
        public static let haloSRGB = Obsidian.RGB.darkInk
        public static let halo = haloSRGB.color
        /// Ring thickness at 1.0×.
        public static let width: CGFloat = 2
        /// Space between the control's edge and the ring at 1.0×.
        public static let gap: CGFloat = 1.5
        /// Halo thickness at 1.0×.
        public static let haloWidth: CGFloat = 1

        /// Every surface a drawn control sits on, as opaque sRGB: the Radar and window glass stops, the popover glass,
        /// the Teatro stage, cards and bands, the main window's glass cards and the Obsidian surfaces.
        public static var backgrounds: [(name: String, color: SRGB)] {
            VetoGlass.paneStops.enumerated().map { ("VetoGlass.paneStops[\($0.offset)]", $0.element.color) }
                + VetoGlass.popoverStops.enumerated().map { ("VetoGlass.popoverStops[\($0.offset)]", $0.element) }
                + [("VetoGlass.row", VetoGlass.rowSRGB),
                   ("TheaterGlass.stageTop", MiniBoxTheaterGlass.stageTop), ("TheaterGlass.stageMiddle", MiniBoxTheaterGlass.stageMiddle),
                   ("TheaterGlass.stageBottom", MiniBoxTheaterGlass.stageBottom), ("TheaterGlass.card", MiniBoxTheaterGlass.cardSRGB),
                   ("TheaterGlass.band", MiniBoxTheaterGlass.bandSRGB),
                   ("GlassShell.card", GlassShell.cardSRGB), ("GlassShell.selected", GlassShell.selectedSRGB)]
                + Obsidian.RGB.surfaces
        }
    }
}

// MARK: - Theater glass (moved here from MiniBoxVisualCanvasView.swift on 2026-12-15: it is a token set)

/// The Radar glass, opaque, so the stage reads the same over any desktop and from 1 m away.
/// Cards are deep navy glass; every Obsidian ink keeps its contrast on them (`VisualCanvasRenderTests`).
public enum MiniBoxTheaterGlass {
    public typealias SRGB = MiniBoxTheme.SRGB
    /// The three stops of the Radar pane, without the desktop behind them.
    public static let stageTop = SRGB(r: 0.118, g: 0.161, b: 0.298)     // #1E294C
    public static let stageMiddle = SRGB(r: 0.098, g: 0.102, b: 0.212)  // #191A36
    public static let stageBottom = SRGB(r: 0.055, g: 0.090, b: 0.153)  // #0E1727
    /// Readable glass panels on the stage.
    public static let cardSRGB = SRGB(r: 0.047, g: 0.078, b: 0.137)     // #0C1423
    public static let cardOpacity = 0.72
    /// Top bar and dock: a darker band so the controls stay calm.
    public static let bandSRGB = SRGB(r: 0.039, g: 0.059, b: 0.106)     // #0A0F1B
    public static let bandOpacity = 0.82
    /// Secondary text placed straight on the stage gradient.
    public static let stageMuted = SRGB(r: 0.81, g: 0.85, b: 0.92)      // #CFD9EB
    public static let ink = SRGB(r: 1, g: 1, b: 1)

    public static var stage: LinearGradient {
        LinearGradient(colors: [stageTop.color, stageMiddle.color, stageBottom.color], startPoint: .top, endPoint: .bottom)
    }
    public static var card: Color { cardSRGB.color.opacity(cardOpacity) }
    public static var band: Color { bandSRGB.color.opacity(bandOpacity) }
    public static var rim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)
    }
    public static let hairline = Color.white.opacity(0.12)

    /// A card over the lightest stage stop, as the eye sees it: the worst case for light inks.
    public static var cardOnStage: SRGB { blend(cardSRGB, over: stageTop, opacity: cardOpacity) }
    public static var bandOnStage: SRGB { blend(bandSRGB, over: stageTop, opacity: bandOpacity) }

    static func blend(_ top: SRGB, over base: SRGB, opacity: Double) -> SRGB {
        SRGB(r: top.r * opacity + base.r * (1 - opacity),
             g: top.g * opacity + base.g * (1 - opacity),
             b: top.b * opacity + base.b * (1 - opacity))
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
