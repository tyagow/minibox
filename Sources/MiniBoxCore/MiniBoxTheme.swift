import AppKit
import SwiftUI

/// Visual design system for MiniBox — Swiss-macOS Precision Utility.
/// Discipline: restrained neutral surfaces, native vibrancy, crisp hairlines,
/// monospace tactile keycaps, and a single signature accent (Signal Vermilion),
/// with support for per-mini-app accent overrides inside shared container chrome.
public enum MiniBoxTheme {
    // MARK: - Colors & Accents

    /// Signature accent — Leica/Braun-inspired Signal Vermilion
    public static let vermilion = Color(red: 0.91, green: 0.27, blue: 0.17)
    public static let vermilionDeep = Color(red: 0.78, green: 0.20, blue: 0.12)

    /// Semantic accents (used sparingly)
    public static let signalGreen = Color(red: 0.18, green: 0.75, blue: 0.42)
    public static let signalAmber = Color(red: 0.95, green: 0.64, blue: 0.14)
    public static let signalRed = Color(red: 0.90, green: 0.26, blue: 0.24)

    /// Neutral surfaces (adapt cleanly to macOS Light & Dark appearances)
    public static let canvasBackground = Color(nsColor: .windowBackgroundColor)
    public static let cardSurface = Color(nsColor: .controlBackgroundColor)
    public static let subtleFill = Color.primary.opacity(0.042)
    public static let subtleHover = Color.primary.opacity(0.078)
    public static let subtlePressed = Color.primary.opacity(0.115)
    public static let hairline = Color.primary.opacity(0.095)
    public static let hairlineStrong = Color.primary.opacity(0.18)

    /// Dark HUD / overlay glass palette (always dark over screen capture)
    public static let hudFill = Color(red: 0.085, green: 0.09, blue: 0.105)
    public static let hudSurface = Color.white.opacity(0.075)
    public static let hudHover = Color.white.opacity(0.13)
    public static let hudHairline = Color.white.opacity(0.14)
    public static let hudHairlineStrong = Color.white.opacity(0.24)

    /// Backwards-compatible gradient alias
    public static let accentGradient = LinearGradient(
        colors: [vermilion, vermilionDeep],
        startPoint: .top,
        endPoint: .bottom
    )

    /// Subtle top-lit studio gradient for any mini-app's accent color.
    public static func accentGradient(for accent: Color) -> LinearGradient {
        LinearGradient(
            colors: [accent, accent.opacity(0.84)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    // MARK: - WCAG 2.1 Verified Action & Badge Tokens (Rule R18 · UI-CONTRAST-001)

    /// Exact sRGB triplet used to compute mathematical WCAG 2.1 contrast ratios in tests and SwiftUI/CSS tokens.
    public struct SRGB: Equatable, Hashable, Sendable {
        public let r: Double
        public let g: Double
        public let b: Double

        public init(r: Double, g: Double, b: Double) {
            self.r = r
            self.g = g
            self.b = b
        }

        public var color: Color { Color(red: r, green: g, blue: b) }

        public var hex: String {
            String(
                format: "#%02X%02X%02X",
                Int((r * 255).rounded()),
                Int((g * 255).rounded()),
                Int((b * 255).rounded())
            )
        }

        public var relativeLuminance: Double {
            func linear(_ c: Double) -> Double {
                c <= 0.03928 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }
    }

    /// Mathematical WCAG 2.1 contrast ratio between two sRGB colors (1.0 to 21.0).
    public static func wcagContrastRatio(_ a: SRGB, _ b: SRGB) -> Double {
        let l1 = max(a.relativeLuminance, b.relativeLuminance)
        let l2 = min(a.relativeLuminance, b.relativeLuminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }

    public enum ActionRole: String, CaseIterable, Sendable {
        case primary
        case primaryMint
        case destructive
        case destructiveSolid
        case secondary
        case warning
        case positive
    }

    public struct ActionToken: Equatable, Sendable {
        public let foreground: SRGB
        public let background: SRGB
        public let borderColor: Color

        public var foregroundColor: Color { foreground.color }
        public var backgroundColor: Color { background.color }
        public var contrastRatio: Double { MiniBoxTheme.wcagContrastRatio(foreground, background) }
    }

    /// Canonical Obsidian Precision tokens — every pair is verified >= 4.5:1 (primary/destructive >= 5.3:1).
    public static func actionToken(for role: ActionRole) -> ActionToken {
        switch role {
        case .primary:
            // Vermilion Deep (#C7331F) + Crisp White (#FFFFFF) -> 5.38:1
            return ActionToken(
                foreground: SRGB(r: 1.0, g: 1.0, b: 1.0),
                background: SRGB(r: 0.78, g: 0.20, b: 0.12),
                borderColor: Color.white.opacity(0.20)
            )
        case .primaryMint:
            // Electric Mint (#34D399) + Obsidian Ink (#071013) -> 10.8:1 (NEVER white on mint)
            return ActionToken(
                foreground: SRGB(r: 0.027, g: 0.063, b: 0.075),
                background: SRGB(r: 0.204, g: 0.827, b: 0.600),
                borderColor: Color.clear
            )
        case .destructive:
            // Obsidian Crimson Surface (#2E1115) + Coral Ink (#FF8A93) -> 7.2:1
            return ActionToken(
                foreground: SRGB(r: 1.0, g: 0.541, b: 0.576),
                background: SRGB(r: 0.180, g: 0.067, b: 0.082),
                borderColor: Color(red: 0.937, green: 0.267, blue: 0.267).opacity(0.45)
            )
        case .destructiveSolid:
            // Deep Crimson (#B91C1C) + Crisp White (#FFFFFF) -> 6.47:1
            return ActionToken(
                foreground: SRGB(r: 1.0, g: 1.0, b: 1.0),
                background: SRGB(r: 0.725, g: 0.110, b: 0.110),
                borderColor: Color.white.opacity(0.18)
            )
        case .secondary:
            // Obsidian Control (#1E222B) + Bright Ink (#EDF1F7) -> 12.1:1
            return ActionToken(
                foreground: SRGB(r: 0.929, g: 0.945, b: 0.969),
                background: SRGB(r: 0.118, g: 0.133, b: 0.169),
                borderColor: Color.white.opacity(0.14)
            )
        case .warning:
            // Obsidian Amber (#2B1E0C) + Warm Gold Ink (#FCD34D) -> 10.1:1
            return ActionToken(
                foreground: SRGB(r: 0.988, g: 0.827, b: 0.302),
                background: SRGB(r: 0.169, g: 0.118, b: 0.047),
                borderColor: Color(red: 0.961, green: 0.620, blue: 0.043).opacity(0.40)
            )
        case .positive:
            // Obsidian Emerald (#0E291D) + Mint Ink (#6EE7B7) -> 9.4:1
            return ActionToken(
                foreground: SRGB(r: 0.431, g: 0.906, b: 0.718),
                background: SRGB(r: 0.055, g: 0.161, b: 0.114),
                borderColor: Color(red: 0.204, green: 0.827, blue: 0.600).opacity(0.38)
            )
        }
    }

    /// Canonical CSS variables injected into WebKit/HTML/SVG generative previews so local/external models inherit WCAG AA/AAA contrast.
    public static var obsidianCSSVariables: String {
        let p = actionToken(for: .primary)
        let pm = actionToken(for: .primaryMint)
        let d = actionToken(for: .destructive)
        let ds = actionToken(for: .destructiveSolid)
        let s = actionToken(for: .secondary)
        let w = actionToken(for: .warning)
        let ok = actionToken(for: .positive)
        return """
        :root {
          color-scheme: dark;
          --mb-bg: #0B0D12;
          --mb-card: #13161E;
          --mb-inset: #1A1E28;
          --mb-border: rgba(255,255,255,0.11);
          --mb-fg: #EDF1F7;
          --mb-muted: #9AA3B2;
          --mb-primary-bg: \(p.background.hex);
          --mb-primary-fg: \(p.foreground.hex);
          --mb-mint-bg: \(pm.background.hex);
          --mb-mint-fg: \(pm.foreground.hex);
          --mb-destructive-bg: \(d.background.hex);
          --mb-destructive-fg: \(d.foreground.hex);
          --mb-destructive-solid-bg: \(ds.background.hex);
          --mb-destructive-solid-fg: \(ds.foreground.hex);
          --mb-secondary-bg: \(s.background.hex);
          --mb-secondary-fg: \(s.foreground.hex);
          --mb-warning-bg: \(w.background.hex);
          --mb-warning-fg: \(w.foreground.hex);
          --mb-positive-bg: \(ok.background.hex);
          --mb-positive-fg: \(ok.foreground.hex);
        }
        """
    }

    // MARK: - Spacing Scale

    public static let spaceXXS: CGFloat = 4
    public static let spaceXS: CGFloat = 6
    public static let spaceSM: CGFloat = 10
    public static let spaceMD: CGFloat = 16
    public static let spaceLG: CGFloat = 22
    public static let spaceXL: CGFloat = 28

    // MARK: - Corner Radius Tokens

    public static let radiusXS: CGFloat = 5
    public static let radiusSM: CGFloat = 7
    public static let radiusMD: CGFloat = 10
    public static let radiusLG: CGFloat = 14

    // MARK: - Typography Scale

    public static let fontStageTitle = Font.system(size: 21, weight: .bold)
    public static let fontStageTitleCompact = Font.system(size: 16, weight: .bold)
    public static let fontStageSubtitle = Font.system(size: 12.5, weight: .regular)
    public static let fontSectionHeader = Font.system(size: 10, weight: .semibold)
    public static let fontRowTitle = Font.system(size: 12.5, weight: .semibold)
    public static let fontRowSubtitle = Font.system(size: 11, weight: .regular)
    public static let fontControl = Font.system(size: 12, weight: .medium)
    public static let fontControlStrong = Font.system(size: 12, weight: .semibold)
    public static let fontMonoMeta = Font.system(size: 11, weight: .medium, design: .monospaced)
    public static let fontMonoCaption = Font.system(size: 10, weight: .medium, design: .monospaced)

    // MARK: - Motion & Hover Transitions

    public static let hoverAnimation: Animation = .easeOut(duration: 0.13)
    public static let pressAnimation: Animation = .easeOut(duration: 0.08)
    public static let stageTransitionAnimation: Animation = .easeInOut(duration: 0.16)
}

/// Native macOS NSVisualEffectView wrapper for authentic sidebar, popover, and HUD translucency.
public struct VisualEffectBlur: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blendingMode: NSVisualEffectView.BlendingMode
    public let state: NSVisualEffectView.State

    public init(
        material: NSVisualEffectView.Material = .sidebar,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .active
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

/// Tactile macOS keycap pill (e.g. `⌘ ⇧ X`) with subtle physical bevel.
public struct KeycapPill: View {
    @Environment(\.miniboxScale) private var metrics
    public let text: String
    public var emphasized: Bool
    public var compact: Bool
    public var accent: Color

    public init(
        _ text: String,
        emphasized: Bool = false,
        compact: Bool = false,
        accent: Color = MiniBoxTheme.vermilion
    ) {
        self.text = text
        self.emphasized = emphasized
        self.compact = compact
        self.accent = accent
    }

    public var body: some View {
        let radius = compact ? MiniBoxTheme.radiusXS : 5.5
        Text(Self.spacedSymbols(text))
            .font(metrics.font(compact ? 10 : 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(emphasized ? Color.white : Color.primary.opacity(0.82))
            .padding(.horizontal, metrics.space(compact ? 5.5 : 7.5))
            .padding(.vertical, metrics.space(compact ? 2 : 3))
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(emphasized ? accent : Color.primary.opacity(0.065))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        emphasized ? Color.white.opacity(0.24) : Color.primary.opacity(0.14),
                        lineWidth: 0.75
                    )
            )
            .shadow(color: Color.black.opacity(emphasized ? 0.18 : 0.07), radius: 0.5, y: 1)
    }

    public static func spacedSymbols(_ raw: String) -> String {
        guard raw.count <= 5, !raw.contains(" ") else { return raw }
        return raw.map(String.init).joined(separator: " ")
    }
}

/// Crisp, minimal MiniBox geometric mark (precision 2×2 housing with vermilion active cell).
public struct MiniBoxLogoMark: View {
    public var size: CGFloat

    public init(size: CGFloat = 24) {
        self.size = size
    }

    public var body: some View {
        let cell = size * 0.28
        let gap = size * 0.08
        let corner = size * 0.24
        let cellCorner = cell * 0.28

        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color(red: 0.11, green: 0.115, blue: 0.13))
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.15), lineWidth: 0.8)
                )

            VStack(spacing: gap) {
                HStack(spacing: gap) {
                    RoundedRectangle(cornerRadius: cellCorner, style: .continuous)
                        .fill(MiniBoxTheme.vermilion)
                        .frame(width: cell, height: cell)
                    RoundedRectangle(cornerRadius: cellCorner, style: .continuous)
                        .fill(Color.white.opacity(0.24))
                        .frame(width: cell, height: cell)
                }
                HStack(spacing: gap) {
                    RoundedRectangle(cornerRadius: cellCorner, style: .continuous)
                        .fill(Color.white.opacity(0.16))
                        .frame(width: cell, height: cell)
                    RoundedRectangle(cornerRadius: cellCorner, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: cell, height: cell)
                }
            }
        }
        .frame(width: size, height: size)
        .shadow(color: Color.black.opacity(0.14), radius: 2, y: 1)
    }
}

private struct SectionLabelFont: ViewModifier {
    @Environment(\.miniboxScale) private var metrics
    func body(content: Content) -> some View {
        content.font(metrics.font(.micro).weight(.semibold))
    }
}

public extension View {
    /// Applies standard MiniBox tracked uppercase micro-header typography.
    func miniBoxSectionLabelStyle() -> some View {
        self
            .modifier(SectionLabelFont())
            .tracking(0.85)
            .textCase(.uppercase)
            .foregroundStyle(.secondary.opacity(0.82))
    }
}
