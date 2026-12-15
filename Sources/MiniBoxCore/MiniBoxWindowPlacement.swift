import AppKit

/// The one rule for where a MiniBox window may open or come back: whole, inside the visible part of a monitor that
/// exists now.
///
/// Frames are AppKit desktop coordinates: the origin is the bottom-left corner of the monitor with the menu bar, and
/// other monitors may sit at negative x or y. `screens` are `NSScreen.visibleFrame`s, so the menu bar and the Dock are
/// already cut away. The first screen is the main one (the one with the menu bar), as in `NSScreen.screens`.
///
/// - A frame that a monitor shows at least 40 % of stays on that monitor. It moves just enough to be whole, keeps the
///   user's size when that fits and shrinks only when the monitor is smaller.
/// - A frame on a monitor that is gone, or with less than 40 % on any monitor, is a lost place. It opens centered on
///   the monitor with the pointer, else on the main monitor.
///
/// Only opening, restoring and a change of monitors use this rule. A window the user is dragging is never moved (R11).
public enum MiniBoxWindowPlacement {
    /// Below this share on its best monitor, a saved place is a remnant of an unplugged monitor or of an old layout.
    public static let minimumOverlap: CGFloat = 0.4
    public static let unlimited = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

    /// The share of `frame` that `screen` shows, against the part of the window that could fit on that monitor.
    /// A window larger than the monitor that covers all of it counts as 1.
    public static func overlap(_ frame: CGRect, on screen: CGRect) -> CGFloat {
        let shown = frame.intersection(screen)
        guard !shown.isNull, !shown.isEmpty, frame.width > 0, frame.height > 0 else { return 0 }
        let room = min(frame.width, screen.width) * min(frame.height, screen.height)
        return room > 0 ? min(1, shown.width * shown.height / room) : 0
    }

    /// The monitor a frame belongs to: the one that shows most of it, when that is at least 40 %.
    public static func owner(of frame: CGRect, screens: [CGRect]) -> CGRect? {
        var best: (screen: CGRect, share: CGFloat)?
        for screen in screens {
            let share = overlap(frame, on: screen)
            if share >= minimumOverlap, share > (best?.share ?? 0) { best = (screen, share) }
        }
        return best?.screen
    }

    /// The visible frame a window belongs to: its owner, else `preferred` (the monitor with the pointer), else the main one.
    public static func home(for frame: CGRect, screens: [CGRect], preferred: CGRect? = nil) -> CGRect? {
        owner(of: frame, screens: screens) ?? usable(preferred) ?? screens.first
    }

    /// Where a window with this saved or proposed frame opens. See the type's comment for the rule.
    public static func fit(_ frame: CGRect, screens: [CGRect], preferred: CGRect? = nil, minimum: CGSize = .zero,
                           maximum: CGSize = unlimited, margin: CGFloat = 0) -> CGRect {
        guard let fallback = usable(preferred) ?? screens.first else { return frame }
        if let owner = owner(of: frame, screens: screens) {
            return clamp(frame, into: owner, minimum: minimum, maximum: maximum, margin: margin)
        }
        return centered(frame.size, in: fallback, minimum: minimum, maximum: maximum, margin: margin)
    }

    /// Opens on one chosen monitor: the place is kept when that monitor shows at least 40 % of it, else it is centered.
    public static func fit(_ frame: CGRect, on screen: CGRect, minimum: CGSize = .zero, maximum: CGSize = unlimited,
                           margin: CGFloat = 0) -> CGRect {
        overlap(frame, on: screen) >= minimumOverlap
            ? clamp(frame, into: screen, minimum: minimum, maximum: maximum, margin: margin)
            : centered(frame.size, in: screen, minimum: minimum, maximum: maximum, margin: margin)
    }

    /// Whole inside `screen`, moved as little as possible. The top edge stays where it was when the window shrinks,
    /// because the title bar is where the user grabs it.
    public static func clamp(_ frame: CGRect, into screen: CGRect, minimum: CGSize = .zero, maximum: CGSize = unlimited,
                             margin: CGFloat = 0) -> CGRect {
        let area = inset(screen, margin)
        let size = self.size(frame.size, in: area, minimum: minimum, maximum: maximum)
        let x = min(max(frame.minX, area.minX), area.maxX - size.width)
        let top = min(max(frame.maxY, area.minY + size.height), area.maxY)
        return CGRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }

    public static func centered(_ size: CGSize, in screen: CGRect, minimum: CGSize = .zero, maximum: CGSize = unlimited,
                                margin: CGFloat = 0) -> CGRect {
        let area = inset(screen, margin)
        let size = self.size(size, in: area, minimum: minimum, maximum: maximum)
        // Rounded toward the inside, so half a point never crosses the edge.
        let x = min(max((area.midX - size.width / 2).rounded(), area.minX), area.maxX - size.width)
        let y = min(max((area.midY - size.height / 2).rounded(), area.minY), area.maxY - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// True when one monitor shows all of the frame. One point of tolerance for rounding at the edges.
    public static func isWhole(_ frame: CGRect, on screens: [CGRect]) -> Bool {
        screens.contains { $0.insetBy(dx: -1, dy: -1).contains(frame) }
    }

    /// What `NSWindow.constrainFrameRect(_:to:)` returns for a MiniBox window. AppKit pulls a window toward the main
    /// monitor's menu bar; with a monitor stacked above, that leaves it split across both. A whole frame stays as it
    /// is, AppKit's answer is used when it is whole, and otherwise the shared rule decides.
    public static func constrained(_ proposed: CGRect, system: CGRect, screens: [CGRect], preferred: CGRect?) -> CGRect {
        if screens.isEmpty || isWhole(proposed, on: screens) { return proposed }
        if isWhole(system, on: screens) { return system }
        return fit(proposed, screens: screens, preferred: preferred)
    }

    // MARK: Live monitors

    /// The visible frames of the monitors that exist now, the main one first.
    @MainActor public static var screens: [CGRect] { NSScreen.screens.map(\.visibleFrame) }

    /// The visible frame of the monitor with the pointer.
    @MainActor public static var pointerScreen: CGRect? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(pointer) }?.visibleFrame
    }

    /// `fit(_:screens:preferred:)` with the monitors that exist now and the pointer's monitor.
    @MainActor public static func fitOnScreens(_ frame: CGRect, minimum: CGSize = .zero, maximum: CGSize = unlimited,
                                               margin: CGFloat = 0) -> CGRect {
        fit(frame, screens: screens, preferred: pointerScreen, minimum: minimum, maximum: maximum, margin: margin)
    }

    /// `home(for:screens:preferred:)` with the monitors that exist now and the pointer's monitor.
    @MainActor public static func homeOnScreens(for frame: CGRect) -> CGRect? {
        home(for: frame, screens: screens, preferred: pointerScreen)
    }

    /// The body of every MiniBox `constrainFrameRect(_:to:)` override. A drag in progress and full screen keep
    /// AppKit's own answer, so the user moves the window freely across monitors (R11).
    @MainActor public static func constrain(_ proposed: CGRect, in window: NSWindow, system: () -> CGRect) -> CGRect {
        guard !window.styleMask.contains(.fullScreen), NSEvent.pressedMouseButtons == 0,
              !MiniBoxWindowDrag.shared.isMoving(window) else { return system() }
        return constrained(proposed, system: system(), screens: screens, preferred: pointerScreen)
    }

    // MARK: Helpers

    private static func usable(_ preferred: CGRect?) -> CGRect? {
        guard let preferred, preferred.width > 0, preferred.height > 0 else { return nil }
        return preferred
    }

    private static func inset(_ screen: CGRect, _ margin: CGFloat) -> CGRect {
        guard margin > 0, screen.width > margin * 4, screen.height > margin * 4 else { return screen }
        return screen.insetBy(dx: margin, dy: margin)
    }

    private static func size(_ size: CGSize, in area: CGRect, minimum: CGSize, maximum: CGSize) -> CGSize {
        CGSize(width: min(area.width, min(maximum.width, max(minimum.width, size.width))),
               height: min(area.height, min(maximum.height, max(minimum.height, size.height))))
    }
}

/// A titled MiniBox window. AppKit's own placement may not split it across monitors stacked one above the other.
@MainActor
// minibox-audit:ignore APPKIT-004 -- A base class, not a window: every site that makes one installs MiniBoxWindowDragInstaller.
open class MiniBoxPlacedWindow: NSWindow {
    open override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        MiniBoxWindowPlacement.constrain(frameRect, in: self) { super.constrainFrameRect(frameRect, to: screen) }
    }
}
