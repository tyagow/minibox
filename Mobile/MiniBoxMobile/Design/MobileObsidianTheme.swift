import SwiftUI

// Obsidian tokens for iPhone and iPad (docs/STYLE_GUIDE.md §§1–4). SwiftUI only,
// so this file is compiled into both the app and the widget extension.
// Measured WCAG contrast on the canvas #0B0D12 (and on the #1A1E28 inset): ink 17.1:1 (14.7),
// muted 7.6:1 (6.6), emerald 12.8:1 (10.9), amber 13.5:1 (11.6), coral 8.6:1 (7.4).
// Action roles keep ≥ 5.3:1 ink-on-surface (see ActionRole.contrast).

public enum MobileObsidian {
    // Surfaces: three tonal layers at most.
    public static let canvas = Color(hex: 0x0B0D12)
    public static let card = Color(hex: 0x13161E)
    public static let inset = Color(hex: 0x1A1E28)
    public static let hairline = Color.white.opacity(0.09)
    public static let insetHairline = Color.white.opacity(0.11)
    public static let divider = Color.white.opacity(0.08)

    // Ink.
    public static let ink = Color(hex: 0xEDF1F7)
    public static let muted = Color(hex: 0x9AA3B2)

    // Signals. Used as text/glyph color on dark fills, never as a fill under white text.
    public static let emerald = Color(hex: 0x6EE7B7)
    public static let amber = Color(hex: 0xFCD34D)
    public static let coral = Color(hex: 0xFF8A93)

    /// Obsidian Ink for text on solid emerald or amber pills.
    public static let obsidianInk = Color(hex: 0x071013)

    public enum Spacing {
        public static let xxs: CGFloat = 4
        public static let xs: CGFloat = 6
        public static let sm: CGFloat = 10
        public static let md: CGFloat = 16
        public static let lg: CGFloat = 22
        public static let xl: CGFloat = 28
    }

    public enum Radius {
        public static let xs: CGFloat = 5
        public static let sm: CGFloat = 7
        public static let md: CGFloat = 10
        public static let lg: CGFloat = 14
    }

    /// Apple HIG minimum touch target.
    public static let minTouch: CGFloat = 44

    /// Canonical semantic action roles (STYLE_GUIDE §2). `contrast` is the measured ink-on-surface ratio.
    public enum ActionRole: Sendable {
        case primaryMint, primary, secondary, destructive, destructiveSolid, warning, positive

        public var surface: Color {
            switch self {
            case .primaryMint: Color(hex: 0x34D399)
            case .primary: Color(hex: 0xC7331F)
            case .secondary: Color(hex: 0x1E222B)
            case .destructive: Color(hex: 0x2E1115)
            case .destructiveSolid: Color(hex: 0xB91C1C)
            case .warning: Color(hex: 0x2B1E0C)
            case .positive: Color(hex: 0x0E291D)
            }
        }

        public var ink: Color {
            switch self {
            case .primaryMint: MobileObsidian.obsidianInk
            case .primary, .destructiveSolid: .white
            case .secondary: MobileObsidian.ink
            case .destructive: MobileObsidian.coral
            case .warning: MobileObsidian.amber
            case .positive: MobileObsidian.emerald
            }
        }

        public var border: Color {
            switch self {
            case .primaryMint: .clear
            case .primary: Color.white.opacity(0.20)
            case .secondary: Color.white.opacity(0.14)
            case .destructive: Color(red: 239 / 255, green: 68 / 255, blue: 68 / 255).opacity(0.45)
            case .destructiveSolid: Color.white.opacity(0.18)
            case .warning: Color(red: 245 / 255, green: 158 / 255, blue: 11 / 255).opacity(0.40)
            case .positive: Color(red: 52 / 255, green: 211 / 255, blue: 153 / 255).opacity(0.38)
            }
        }

        /// Measured WCAG 2.1 ratio of `ink` on `surface`.
        public var contrast: Double {
            switch self {
            case .primaryMint: 10.0
            case .primary: 5.4
            case .secondary: 14.0
            case .destructive: 7.7
            case .destructiveSolid: 6.5
            case .warning: 11.3
            case .positive: 10.2
            }
        }
    }
}

public extension Color {
    /// 24-bit RGB literal, e.g. `Color(hex: 0x0B0D12)`.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

// MARK: - Shared chrome

/// Card surface: #13161E with a 1 px hairline, 14 pt corners.
public struct MobileCardSurface: ViewModifier {
    public func body(content: Content) -> some View {
        content
            .background(MobileObsidian.card, in: RoundedRectangle(cornerRadius: MobileObsidian.Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MobileObsidian.Radius.lg, style: .continuous)
                .strokeBorder(MobileObsidian.hairline, lineWidth: 1))
    }
}

/// Inset surface: #1A1E28 with a 1 px hairline, 10 pt corners.
public struct MobileInsetSurface: ViewModifier {
    public func body(content: Content) -> some View {
        content
            .background(MobileObsidian.inset, in: RoundedRectangle(cornerRadius: MobileObsidian.Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MobileObsidian.Radius.md, style: .continuous)
                .strokeBorder(MobileObsidian.insetHairline, lineWidth: 1))
    }
}

public extension View {
    func mobileCardSurface() -> some View { modifier(MobileCardSurface()) }
    func mobileInsetSurface() -> some View { modifier(MobileInsetSurface()) }
}

/// Button style for semantic roles. Minimum 44 pt target, words plus glyphs, Reduce Motion aware.
public struct MobileActionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    let role: MobileObsidian.ActionRole
    let fillWidth: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ role: MobileObsidian.ActionRole, fillWidth: Bool = false) {
        self.role = role
        self.fillWidth = fillWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        let role = enabled ? self.role : .secondary
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(role.ink)
            .padding(.horizontal, MobileObsidian.Spacing.md)
            .frame(minWidth: MobileObsidian.minTouch, maxWidth: fillWidth ? .infinity : nil,
                   minHeight: MobileObsidian.minTouch)
            .background(role.surface, in: RoundedRectangle(cornerRadius: MobileObsidian.Radius.sm, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MobileObsidian.Radius.sm, style: .continuous)
                .strokeBorder(role.border, lineWidth: 1))
            .opacity(!enabled ? 0.54 : configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

/// Small status pill: tone ink on the tone's dark surface.
public struct MobilePill: View {
    let text: String
    let systemImage: String?
    let role: MobileObsidian.ActionRole

    public init(_ text: String, systemImage: String? = nil, role: MobileObsidian.ActionRole = .secondary) {
        self.text = text
        self.systemImage = systemImage
        self.role = role
    }

    public var body: some View {
        HStack(spacing: MobileObsidian.Spacing.xxs) {
            if let systemImage { Image(systemName: systemImage).imageScale(.small) }
            Text(text).lineLimit(1)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(role.ink)
        .padding(.horizontal, MobileObsidian.Spacing.sm)
        .padding(.vertical, MobileObsidian.Spacing.xxs)
        .background(role.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(role.border, lineWidth: 1))
    }
}
