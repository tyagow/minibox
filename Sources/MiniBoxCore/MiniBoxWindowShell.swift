import AppKit
import SwiftUI

// docs/DESIGN_SYSTEM.md §6.4: the one glass every window, panel, desk card and popover wears.
// The main window is clear glass over the desktop; everything that floats on its own wears the Radar's deep navy glass,
// so it reads the same over any wallpaper. Pure values and views only (R02).

public extension MiniBoxTheme {
    /// The Radar glass: deep navy panes and cards, white and pearl ink. Coral only for "precisa de você", mint for actions.
    enum VetoGlass {
        // Inks: white for titles, pearl for sentences, mist for metadata. All pass on the lightest pane stop.
        public static let primary = Color.white
        public static let secondarySRGB = SRGB(r: 0.90, g: 0.92, b: 0.98)
        public static let secondary = secondarySRGB.color
        public static let tertiary = MiniBoxTheaterGlass.stageMuted.color
        public static let filteredSRGB = SRGB(r: 0.76, g: 0.82, b: 0.88)
        public static let filtered = filteredSRGB.color
        /// Warm accents of the Radar bar and lens buttons, and the mint of numbers that move.
        public static let amberSRGB = SRGB(r: 1, g: 0.82, b: 0.55)
        public static let amber = amberSRGB.color
        public static let orangeSRGB = SRGB(r: 1, g: 0.76, b: 0.49)
        public static let orange = orangeSRGB.color
        public static let edge = SRGB(r: 1, g: 0.62, b: 0.28).color
        public static let metricSRGB = GlassShell.sendSRGB
        public static let metric = GlassShell.send

        // The window pane over a blur: three navy stops, top to bottom. The numbers feed the contrast tests of each style.
        // The opacities come from rendered pixels over a white desktop at Vidro: below them orange and filtered text
        // drop under 4.5:1 (RadarGlassTextContrastTests). The main window's Radar reads on this pane too.
        public static let paneStops: [(color: SRGB, opacity: Double)] = [
            (SRGB(r: 0.165, g: 0.225, b: 0.418), 0.96), (SRGB(r: 0.153, g: 0.156, b: 0.32), 0.92), (SRGB(r: 0.086, g: 0.142, b: 0.235), 0.90),
        ]
        public static let paneTop = paneStops[0].color.color.opacity(paneStops[0].opacity)
        public static let paneMiddle = paneStops[1].color.color.opacity(paneStops[1].opacity)
        public static let paneBottom = paneStops[2].color.color.opacity(paneStops[2].opacity)
        public static var pane: LinearGradient {
            LinearGradient(colors: [paneTop, paneMiddle, paneBottom], startPoint: .top, endPoint: .bottom)
        }
        /// The pane at other opacities, one per stop: the adaptive veil lightens it over a dark desktop (§6.5).
        public static func pane(opacities: [Double]) -> LinearGradient {
            LinearGradient(colors: zip(paneStops, opacities).map { $0.color.color.opacity($1) }, startPoint: .top, endPoint: .bottom)
        }

        // Cards on the pane.
        public static let light = SRGB(r: 0.17, g: 0.22, b: 0.34).color.opacity(0.89)
        public static let shade = SRGB(r: 0.090, g: 0.127, b: 0.23).color.opacity(0.81)
        public static let rowSRGB = SRGB(r: 0.075, g: 0.135, b: 0.215)
        public static let rowOpacity = 0.80
        public static let row = rowSRGB.color.opacity(rowOpacity)
        public static var surface: LinearGradient {
            LinearGradient(colors: [light, shade], startPoint: .topLeading, endPoint: .bottomTrailing)
        }

        // Popovers: nearly opaque so nothing behind them tints the text.
        public static let popoverStops: [SRGB] = [SRGB(r: 0.16, g: 0.21, b: 0.32), SRGB(r: 0.09, g: 0.13, b: 0.21)]
        public static let popoverLight = popoverStops[0].color.opacity(0.98)
        public static let popoverShade = popoverStops[1].color.opacity(0.98)
        public static var popover: LinearGradient {
            LinearGradient(colors: [popoverLight, popoverShade], startPoint: .topLeading, endPoint: .bottomTrailing)
        }

        /// Lines on the lighter navy glass: brighter than Obsidian's 7% on purpose.
        public static let hairline = Color.white.opacity(0.28)
        public static let smokeHighlight = Color.white.opacity(0.13)
        public static var smoke: LinearGradient {
            LinearGradient(colors: [smokeHighlight, .white.opacity(0.045)], startPoint: .top, endPoint: .bottom)
        }
        public static let pearlShade = secondary.opacity(0.89)
        public static var pearl: LinearGradient {
            LinearGradient(colors: [.white, pearlShade, .white.opacity(0.87)], startPoint: .top, endPoint: .bottom)
        }

        /// High-contrast delivery tone tokens (R18). Every `ink` passes WCAG >= 4.5:1 on Vidro, Fosco and Sólido
        /// over both white and black desktops; every `badgeInk` on `badgeFill` passes >= 4.5:1 (attention pairs dark ink with amber).
        public static func deliveryToneStyle(for tone: DeliveryTone) -> DeliveryToneStyle {
            switch tone {
            case .info:
                return DeliveryToneStyle(
                    tone: .info,
                    ink: SRGB(r: 0.902, g: 0.925, b: 0.969),         // #E6ECF7
                    badgeFill: SRGB(r: 0.106, g: 0.149, b: 0.231),   // #1B263B
                    badgeInk: Obsidian.RGB.ink,                      // #EDF1F7
                    dot: SRGB(r: 0.773, g: 0.831, b: 0.925),         // #C5D4EC
                    borderOpacity: 0.34,
                    symbolName: tone.symbolName
                )
            case .queued:
                // Calm sky blue — never red.
                return DeliveryToneStyle(
                    tone: .queued,
                    ink: SRGB(r: 0.659, g: 0.847, b: 1.0),           // #A8D8FF
                    badgeFill: SRGB(r: 0.071, g: 0.153, b: 0.259),   // #122742
                    badgeInk: SRGB(r: 0.659, g: 0.847, b: 1.0),      // #A8D8FF
                    dot: SRGB(r: 0.486, g: 0.769, b: 0.980),         // #7CC4FA
                    borderOpacity: 0.45,
                    symbolName: tone.symbolName
                )
            case .attention:
                // Warm amber fill paired strictly with Obsidian dark ink (#071013) — never white on amber (R18).
                return DeliveryToneStyle(
                    tone: .attention,
                    ink: SRGB(r: 1.0, g: 0.847, b: 0.522),           // #FFD885
                    badgeFill: SRGB(r: 0.961, g: 0.722, b: 0.255),   // #F5B841
                    badgeInk: Obsidian.RGB.darkInk,                  // #071013
                    dot: SRGB(r: 0.961, g: 0.722, b: 0.255),         // #F5B841
                    borderOpacity: 0.55,
                    symbolName: tone.symbolName
                )
            case .live:
                // Verified live green.
                return DeliveryToneStyle(
                    tone: .live,
                    ink: SRGB(r: 0.557, g: 0.941, b: 0.769),         // #8EF0C4
                    badgeFill: SRGB(r: 0.055, g: 0.161, b: 0.114),   // #0E291D
                    badgeInk: SRGB(r: 0.557, g: 0.941, b: 0.769),    // #8EF0C4
                    dot: SRGB(r: 0.294, g: 0.878, b: 0.616),         // #4BE09D
                    borderOpacity: 0.42,
                    symbolName: tone.symbolName
                )
            case .done:
                // Calm completed emerald-mint.
                return DeliveryToneStyle(
                    tone: .done,
                    ink: SRGB(r: 0.749, g: 0.961, b: 0.894),         // #BFF5E4
                    badgeFill: SRGB(r: 0.059, g: 0.176, b: 0.141),   // #0F2D24
                    badgeInk: SRGB(r: 0.749, g: 0.961, b: 0.894),    // #BFF5E4
                    dot: SRGB(r: 0.459, g: 0.910, b: 0.769),         // #75E8C4
                    borderOpacity: 0.38,
                    symbolName: tone.symbolName
                )
            case .failed:
                // High-contrast crimson surface + rose ink (real failures only).
                return DeliveryToneStyle(
                    tone: .failed,
                    ink: SRGB(r: 1.0, g: 0.722, b: 0.745),           // #FFB8BE
                    badgeFill: SRGB(r: 0.180, g: 0.067, b: 0.082),   // #2E1115
                    badgeInk: SRGB(r: 1.0, g: 0.722, b: 0.745),      // #FFB8BE
                    dot: SRGB(r: 0.949, g: 0.361, b: 0.329),         // #F25C54
                    borderOpacity: 0.52,
                    symbolName: tone.symbolName
                )
            }
        }
    }

    /// Semantic delivery status tones shared across Radar, Theater and inline composers (R18 · WCAG >= 4.5:1).
    enum DeliveryTone: String, CaseIterable, Equatable, Hashable, Sendable {
        case info
        case queued
        case attention
        case live
        case done
        case failed

        /// Valid macOS SF Symbol representing this tone.
        public var symbolName: String {
            switch self {
            case .info: "info.circle.fill"
            case .queued: "clock.fill"
            case .attention: "exclamationmark.triangle.fill"
            case .live: "checkmark.circle.fill"
            case .done: "checkmark.seal.fill"
            case .failed: "exclamationmark.octagon.fill"
            }
        }
    }

    /// Contrast-verified palette for a `DeliveryTone`.
    struct DeliveryToneStyle: Equatable, Sendable {
        public let tone: DeliveryTone
        /// Text/icon ink drawn directly on VetoGlass or Obsidian surfaces.
        public let ink: SRGB
        /// Pill/badge fill color (for `.attention`, solid amber paired with dark ink).
        public let badgeFill: SRGB
        /// Ink drawn inside `badgeFill`.
        public let badgeInk: SRGB
        /// Step dot and progress connector accent (never placed under white text).
        public let dot: SRGB
        /// Opacity applied to `dot` for subtle borders and halos.
        public let borderOpacity: Double
        /// Valid macOS SF Symbol for this tone.
        public let symbolName: String

        public var inkColor: Color { ink.color }
        public var badgeFillColor: Color { badgeFill.color }
        public var badgeInkColor: Color { badgeInk.color }
        public var dotColor: Color { dot.color }
        public var borderColor: Color { dot.color.opacity(borderOpacity) }
        public var badgeContrastRatio: Double { MiniBoxTheme.wcagContrastRatio(badgeInk, badgeFill) }
    }

    /// Convenience alias for `VetoGlass.deliveryToneStyle(for:)`.
    static func deliveryToneStyle(for tone: DeliveryTone) -> DeliveryToneStyle {
        VetoGlass.deliveryToneStyle(for: tone)
    }
}

public extension MiniBoxTheme.SRGB {
    /// The same color for AppKit text and attributed strings.
    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
}

/// How the shell meets the window around it.
public enum MiniBoxWindowShellCorners: Sendable {
    /// A borderless panel or desk card: the shell draws the rounded glass, its rim and its clip.
    case rounded
    /// A titled AppKit window: AppKit rounds and rims the window, the shell only fills it.
    case system
}

private struct MiniBoxWindowShellBlurKey: EnvironmentKey { static let defaultValue = true }

public extension EnvironmentValues {
    /// False only in offscreen previews: they cannot sample the desktop, so they draw an invented one behind the shell.
    var miniboxShellNativeBlur: Bool {
        get { self[MiniBoxWindowShellBlurKey.self] }
        set { self[MiniBoxWindowShellBlurKey.self] = newValue }
    }
}

/// The glass of every window outside the main window: the Radar's navy pane over a blur of the desktop,
/// a lit top rim, `GlassShell.windowRadius` corners, and the glass environment so the views inside draw glass cards.
/// How much desktop shows is the app-wide `MiniBoxAppearance` (Vidro, Fosco, Sólido), drawn by `MiniBoxGlassBackdrop`.
public struct MiniBoxWindowShell: ViewModifier {
    @Environment(\.displayScale) private var displayScale
    let corners: MiniBoxWindowShellCorners
    let isOn: Bool

    /// `isOn: false` passes the content through, for a view that is also shown inside the main window.
    public init(corners: MiniBoxWindowShellCorners = .rounded, isOn: Bool = true) {
        self.corners = corners
        self.isOn = isOn
    }

    public static var radius: CGFloat { MiniBoxTheme.GlassShell.windowRadius }

    @ViewBuilder public func body(content: Content) -> some View {
        if isOn { glass(content) } else { content }
    }

    private func glass(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corners == .rounded ? Self.radius : 0, style: .continuous)
        return content
            .foregroundStyle(MiniBoxTheme.VetoGlass.primary)
            .environment(\.miniboxIsGlassShell, true)
            .background { MiniBoxGlassBackdrop(.window).clipShape(shape) }
            .clipShape(shape)
            .overlay {
                if corners == .rounded {
                    shape.strokeBorder(MiniBoxTheme.GlassShell.specularRim, lineWidth: 1 / max(displayScale, 1))
                        .opacity(0.55).allowsHitTesting(false)
                }
            }
            .environment(\.colorScheme, .dark)
    }

}

public extension View {
    /// The one window glass. Apply it to the root view of every NSWindow, NSPanel, FluidPanel and desk card.
    func miniBoxWindowShell(_ corners: MiniBoxWindowShellCorners = .rounded, isOn: Bool = true) -> some View {
        modifier(MiniBoxWindowShell(corners: corners, isOn: isOn))
    }
}

/// AppKit side of the shell: a window that shows only the shell's glass.
@MainActor
public enum MiniBoxWindowShellHost {
    /// Clears the window so the shell's rounded glass is its only surface. Titled windows get the dark appearance
    /// so their title bar matches the pane.
    public static func prepare(_ window: NSWindow) {
        window.hasShadow = true
        window.appearance = NSAppearance(named: .darkAqua)
        if window.styleMask.contains(.titled) && !window.styleMask.contains(.fullSizeContentView) {
            // The system title bar sits above the content and shows the window's own color: the top stage stop.
            window.isOpaque = true
            window.backgroundColor = NSColor(MiniBoxTheaterGlass.stageTop.color)
        } else {
            window.isOpaque = false
            window.backgroundColor = .clear
        }
    }
}
