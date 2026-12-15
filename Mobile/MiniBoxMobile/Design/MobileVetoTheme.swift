import Observation
import SwiftUI

// The one theme of MiniBox on iPhone and iPad: the Mac Radar glass (docs/DESIGN_SYSTEM.md, STYLE_GUIDE.md §6).
// SwiftUI only, so this file is compiled into both the app and the widget extension.
//
// Stage: navy gradient #1E294C → #191A36 → #0E1727 (MiniBoxTheaterGlass on the Mac).
// Cards: deep navy glass. Ink: white titles, pearl sentences, mist metadata.
// Coral #FF8A64 means one thing only: "precisa de você". Mint marks numbers and actions.
//
// Measured WCAG 2.1 contrast on the lightest stage stop #1E294C (the worst case for light inks):
// ink 14.2:1 · pearl 11.9:1 · mist 10.0:1 · coral 6.1:1 · mint 11.6:1 · amber 10.0:1 · danger 7.0:1.
// `VetoThemeTests` recomputes these from the hex values below.

public enum Veto {
    // MARK: Stage

    public static let stageTopHex: UInt32 = 0x1E294C
    public static let stageMiddleHex: UInt32 = 0x191A36
    public static let stageBottomHex: UInt32 = 0x0E1727
    public static let stageTop = Color(hex: stageTopHex)
    public static let stageMiddle = Color(hex: stageMiddleHex)
    public static let stageBottom = Color(hex: stageBottomHex)
    public static var stage: LinearGradient {
        LinearGradient(colors: [stageTop, stageMiddle, stageBottom], startPoint: .top, endPoint: .bottom)
    }
    /// Solid floor for places that cannot draw a gradient (privacy curtain, Live Activity tint).
    public static let canvas = Color(hex: 0x111A30)

    // MARK: Glass (follows the Vidro · Fosco · Sólido setting)

    /// Reading card: #0C1423 over the stage, as transparent as the setting allows.
    public static var card: Color { Glass.card(VetoGlassSettings.shared.step) }
    /// A row or a field inside a card: one tonal step up.
    public static var inset: Color { Glass.inset(VetoGlassSettings.shared.step) }
    /// The bottom band (action bar, dock, search capsule): darker so the controls stay calm.
    public static var band: Color { Glass.band(VetoGlassSettings.shared.step) }

    /// The three glass steps, given explicitly (previews of a step that is not the current one use these).
    public enum Glass {
        public static let cardHex: UInt32 = 0x0C1423
        public static let insetHex: UInt32 = 0x22304F
        public static let bandHex: UInt32 = 0x0A0F1B

        public static func card(_ step: VetoGlassStep) -> Color { Color(hex: cardHex, opacity: step.cardOpacity) }
        public static func inset(_ step: VetoGlassStep) -> Color { Color(hex: insetHex, opacity: step.insetOpacity) }
        public static func band(_ step: VetoGlassStep) -> Color { Color(hex: bandHex, opacity: step.bandOpacity) }
    }
    public static let hairline = Color.white.opacity(0.12)
    public static let insetHairline = Color.white.opacity(0.16)
    public static let divider = Color.white.opacity(0.10)
    public static let rimTop = Color.white.opacity(0.22)
    public static var rim: LinearGradient {
        LinearGradient(colors: [rimTop, .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)
    }
    public static let shadow = Color(hex: 0x050914, opacity: 0.45)

    // MARK: Ink

    public static let ink = Color.white
    public static let pearlHex: UInt32 = 0xE6EBFA
    public static let pearl = Color(hex: pearlHex)
    public static let mistHex: UInt32 = 0xCFD9EB
    public static let mist = Color(hex: mistHex)
    /// Text on a bright fill (pearl, mint, coral).
    public static let darkInk = Color(hex: 0x0F1D36)
    /// The pearl button fill.
    public static var pearlFill: LinearGradient {
        LinearGradient(colors: [.white, pearl.opacity(0.94), Color(hex: 0xD6DEF2)], startPoint: .top, endPoint: .bottom)
    }

    // MARK: Accents

    /// "Precisa de você": the Radar place color. Never under white text.
    public static let coralHex: UInt32 = 0xFF8A64
    public static let coral = Color(hex: coralHex)
    /// Numbers that move and the actions that are safe to take.
    public static let mintHex: UInt32 = 0xBFF2EB
    public static let mint = Color(hex: mintHex)
    /// Warnings that are not about Tiago: missing proof, stale data, "Falta".
    public static let amberHex: UInt32 = 0xFFD18C
    public static let amber = Color(hex: amberHex)
    /// Failed or refused.
    public static let dangerHex: UInt32 = 0xFF9AA2
    public static let danger = Color(hex: dangerHex)

    // MARK: Swipe fills (iOS draws white labels on them: every pair is ≥ 5.6:1)

    /// Swipe left: Arquivar. White on it 6.7:1.
    public static let archiveFillHex: UInt32 = 0x3D5A99
    public static let archiveFill = Color(hex: archiveFillHex)
    /// Swipe right on a decision: its main choice. Coral family, white on it 5.7:1.
    public static let needsYouFillHex: UInt32 = 0xA8492F
    public static let needsYouFill = Color(hex: needsYouFillHex)
    /// Swipe right on an update: Perguntar. Mint family, white on it 6.3:1.
    public static let actionFillHex: UInt32 = 0x1B6B5E
    public static let actionFill = Color(hex: actionFillHex)

    // MARK: Metrics

    public enum Spacing {
        public static let xxs: CGFloat = 4
        public static let xs: CGFloat = 6
        public static let sm: CGFloat = 10
        public static let md: CGFloat = 16
        public static let lg: CGFloat = 22
        public static let xl: CGFloat = 28
    }

    public enum Radius {
        public static let xs: CGFloat = 6
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let card: CGFloat = 20
        public static let stage: CGFloat = 28
    }

    /// Apple HIG minimum touch target.
    public static let minTouch: CGFloat = 44

    public enum Motion {
        public static let settle = Animation.spring(response: 0.30, dampingFraction: 0.86)
        public static let pop = Animation.spring(response: 0.24, dampingFraction: 0.78)
        public static let fade = Animation.easeOut(duration: 0.14)
        /// `nil` when Reduce Motion is on.
        public static func settle(_ reduceMotion: Bool) -> Animation? { reduceMotion ? nil : settle }
    }

    /// Semantic action roles (STYLE_GUIDE §2) drawn in glass. `contrast` is the measured ink-on-surface ratio.
    public enum ActionRole: Sendable {
        case primaryMint, primary, secondary, destructive, destructiveSolid, warning, positive

        public var surface: Color {
            switch self {
            case .primaryMint: Veto.mint
            case .primary: Veto.pearl
            case .secondary: Color(hex: 0x24314F, opacity: 0.86)
            case .destructive: Color(hex: 0x3A1823, opacity: 0.92)
            case .destructiveSolid: Color(hex: 0xB91C1C)
            case .warning: Color(hex: 0x352812, opacity: 0.92)
            case .positive: Color(hex: 0x12322F, opacity: 0.92)
            }
        }

        public var ink: Color {
            switch self {
            case .primaryMint, .primary: Veto.darkInk
            case .destructiveSolid, .secondary: .white
            case .destructive: Veto.danger
            case .warning: Veto.amber
            case .positive: Veto.mint
            }
        }

        public var border: Color {
            switch self {
            case .primaryMint, .primary: .white.opacity(0.55)
            case .secondary: .white.opacity(0.22)
            case .destructive: Veto.danger.opacity(0.45)
            case .destructiveSolid: .white.opacity(0.18)
            case .warning: Veto.amber.opacity(0.40)
            case .positive: Veto.mint.opacity(0.38)
            }
        }

        /// Measured WCAG 2.1 ratio of `ink` on `surface` (opaque part over the stage).
        public var contrast: Double {
            switch self {
            case .primaryMint: 13.7
            case .primary: 14.1
            case .secondary: 13.1
            case .destructive: 7.8
            case .destructiveSolid: 6.5
            case .warning: 10.1
            case .positive: 11.3
            }
        }
    }
}

public extension Color {
    /// 24-bit RGB literal, e.g. `Color(hex: 0x1E294C)`.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// WCAG 2.1 contrast of two opaque sRGB colors given as 24-bit hex.
public enum VetoContrast {
    public static func luminance(_ hex: UInt32) -> Double {
        func channel(_ value: UInt32) -> Double {
            let c = Double(value & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(hex >> 16) + 0.7152 * channel(hex >> 8) + 0.0722 * channel(hex)
    }

    public static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}

// MARK: - Glass step setting

/// How see-through the glass is, on every screen and sheet at once. Same names as the Mac.
/// Every fill is darker than the lightest stage stop, so each ink keeps its contrast at every step.
public enum VetoGlassStep: String, CaseIterable, Identifiable, Sendable {
    case vidro, fosco, solido

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .vidro: "Vidro"
        case .fosco: "Fosco"
        case .solido: "Sólido"
        }
    }
    public var detail: String {
        switch self {
        case .vidro: "O fundo aparece através dos cards."
        case .fosco: "Menos transparente, mais calmo."
        case .solido: "Cards opacos, máximo contraste."
        }
    }
    public var cardOpacity: Double { switch self { case .vidro: 0.62; case .fosco: 0.84; case .solido: 1 } }
    public var insetOpacity: Double { switch self { case .vidro: 0.52; case .fosco: 0.74; case .solido: 1 } }
    public var bandOpacity: Double { switch self { case .vidro: 0.80; case .fosco: 0.92; case .solido: 1 } }
    /// The system blur under the fill. Sólido draws no blur.
    public var blurOpacity: Double { switch self { case .vidro: 0.30; case .fosco: 0.55; case .solido: 0 } }
}

/// The one observable glass setting. Views that read `Veto.card`, `.inset`, `.band` or `vetoGlass` redraw when it changes.
@Observable
public final class VetoGlassSettings: @unchecked Sendable {
    public static let key = "minibox.mobile.glass-step"
    public static let shared = VetoGlassSettings()

    public var step: VetoGlassStep {
        didSet { UserDefaults.standard.set(step.rawValue, forKey: Self.key) }
    }

    public init(defaults: UserDefaults = .standard) {
        step = defaults.string(forKey: Self.key).flatMap(VetoGlassStep.init(rawValue:)) ?? .vidro
    }
}

// MARK: - Stage and glass

/// The navy stage behind every screen and sheet, with one soft coral glow at the top.
public struct VetoStage: View {
    public init() {}

    public var body: some View {
        ZStack {
            Veto.stage
            RadialGradient(colors: [Veto.coral.opacity(0.10), .clear], center: .init(x: 0.85, y: 0.0),
                           startRadius: 0, endRadius: 420)
            RadialGradient(colors: [Color(hex: 0x3A5BA8, opacity: 0.22), .clear], center: .init(x: 0.0, y: 0.35),
                           startRadius: 0, endRadius: 460)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct VetoGlass: ViewModifier {
    @Environment(\.displayScale) private var scale
    let radius: CGFloat
    let fill: Color?
    let urgent: Bool
    var step: VetoGlassStep? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let step = self.step ?? VetoGlassSettings.shared.step
        content.background {
            ZStack(alignment: .leading) {
                if step.blurOpacity > 0 { shape.fill(.ultraThinMaterial).opacity(step.blurOpacity) }
                // Sólido: an opaque floor under any fill, so nothing behind tints the text.
                if step == .solido { shape.fill(Veto.canvas) }
                shape.fill(fill ?? Veto.Glass.card(step))
                if urgent {
                    // The "precisa de você" edge: coral, top to bottom, on the leading side.
                    Rectangle().fill(Veto.coral).frame(width: 4)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Veto.rim, lineWidth: max(1 / scale, 0.5)))
            .shadow(color: Veto.shadow, radius: 12, y: 6)
        }
    }
}

public extension View {
    /// Deep navy glass. `urgent` draws the coral edge of an item that needs Tiago.
    /// `fill` nil = the card glass of the current step. `step` overrides the setting (live previews).
    func vetoGlass(radius: CGFloat = Veto.Radius.card, fill: Color? = nil, urgent: Bool = false,
                   step: VetoGlassStep? = nil) -> some View {
        modifier(VetoGlass(radius: radius, fill: fill, urgent: urgent, step: step))
    }

    func mobileCardSurface() -> some View { vetoGlass(radius: Veto.Radius.lg) }
    func mobileInsetSurface() -> some View { vetoGlass(radius: Veto.Radius.md, fill: Veto.inset) }
}

/// The one button style: pearl capsule for the main choice, glass capsule for the rest.
public struct VetoButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var scale
    var primary = false
    var compact = false
    /// The reader's bottom band: 52 pt choices, as tall as the main Arquivar.
    var tall = false
    /// A semantic tone for a non-primary capsule (for example `.destructive`): its own surface, ink and border.
    var tone: Veto.ActionRole?

    public init(primary: Bool = false, compact: Bool = false, tall: Bool = false, tone: Veto.ActionRole? = nil) {
        self.primary = primary
        self.compact = compact
        self.tall = tall
        self.tone = tone
    }

    public func makeBody(configuration: Configuration) -> some View {
        let tone = primary || !enabled ? nil : self.tone
        return configuration.label
            .font(compact ? .subheadline.weight(.semibold) : .headline)
            .foregroundStyle(enabled ? (primary ? Veto.darkInk : tone?.ink ?? Veto.ink) : Veto.mist)
            .multilineTextAlignment(.center)
            .lineLimit(compact ? 1 : 2)
            .minimumScaleFactor(compact ? 0.75 : 1)
            .padding(.horizontal, compact ? 8 : 14)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: compact ? 38 : tall ? 52 : 48)
            .background {
                if enabled && primary {
                    Capsule().fill(Veto.pearlFill)
                } else {
                    Capsule().fill((tone ?? .secondary).surface.opacity(enabled ? 1 : 0.6))
                }
            }
            .overlay(Capsule().strokeBorder(enabled ? (primary ? Veto.ActionRole.primary.border : tone?.border ?? Veto.hairline)
                                                    : .white.opacity(0.08),
                                            lineWidth: max(1 / scale, 0.5)))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(reduceMotion ? nil : Veto.Motion.fade, value: configuration.isPressed)
    }
}

/// Button style for semantic roles. Minimum 44 pt target, words plus glyphs, Reduce Motion aware.
public struct MobileActionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let role: Veto.ActionRole
    let fillWidth: Bool

    public init(_ role: Veto.ActionRole, fillWidth: Bool = false) {
        self.role = role
        self.fillWidth = fillWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        let role = enabled ? self.role : .secondary
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(role.ink)
            .padding(.horizontal, Veto.Spacing.md)
            .frame(minWidth: Veto.minTouch, maxWidth: fillWidth ? .infinity : nil, minHeight: Veto.minTouch)
            .background(role.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(role.border, lineWidth: 1))
            .opacity(!enabled ? 0.54 : configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : Veto.Motion.fade, value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

/// Small status pill: tone ink on the tone's dark glass.
public struct MobilePill: View {
    let text: String
    let systemImage: String?
    let role: Veto.ActionRole

    public init(_ text: String, systemImage: String? = nil, role: Veto.ActionRole = .secondary) {
        self.text = text
        self.systemImage = systemImage
        self.role = role
    }

    public var body: some View {
        HStack(spacing: Veto.Spacing.xxs) {
            if let systemImage { Image(systemName: systemImage).imageScale(.small) }
            Text(text).lineLimit(1)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(role.ink)
        .padding(.horizontal, Veto.Spacing.sm)
        .padding(.vertical, Veto.Spacing.xxs)
        .background(role.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(role.border, lineWidth: 1))
    }
}

/// A hairline between rows.
public struct VetoLine: View {
    @Environment(\.displayScale) private var scale
    public init() {}
    public var body: some View {
        Rectangle().fill(Veto.hairline).frame(height: max(1 / scale, 0.5))
    }
}
