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
