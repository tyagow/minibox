import AppKit
import SwiftUI

// MARK: - Environment Accent Propagation

private struct MiniAppAccentKey: EnvironmentKey {
    static let defaultValue: Color = MiniBoxTheme.vermilion
}

public extension EnvironmentValues {
    /// Active mini-app accent color propagated by `MiniAppStageContainer` so child
    /// surfaces, buttons, and highlights harmonize automatically with each tool's personality.
    var miniAppAccent: Color {
        get { self[MiniAppAccentKey.self] }
        set { self[MiniAppAccentKey.self] = newValue }
    }
}

// MARK: - Content Density

/// Layout density preset for `MiniAppStageContainer`.
/// Allows individual mini-apps to choose compact inspector density or airy studio whitespace
/// while converging on identical header, divider, and footer geometry.
public enum MiniAppContentDensity: Sendable {
    case compact
    case regular
    case spacious

    public var horizontalPadding: CGFloat {
        switch self {
        case .compact: return 18
        case .regular: return 26
        case .spacious: return 32
        }
    }

    public var headerTopPadding: CGFloat {
        switch self {
        case .compact: return 14
        case .regular: return 26
        case .spacious: return 32
        }
    }

    public var headerBottomPadding: CGFloat {
        switch self {
        case .compact: return 12
        case .regular: return 16
        case .spacious: return 20
        }
    }

    public var contentTopPadding: CGFloat {
        switch self {
        case .compact: return 12
        case .regular: return 6
        case .spacious: return 10
        }
    }

    public var contentBottomPadding: CGFloat {
        switch self {
        case .compact: return 16
        case .regular: return 22
        case .spacious: return 28
        }
    }

    public var sectionSpacing: CGFloat {
        switch self {
        case .compact: return 14
        case .regular: return 22
        case .spacious: return 28
        }
    }

    public var footerVerticalPadding: CGFloat {
        switch self {
        case .compact: return 8
        case .regular: return 10
        case .spacious: return 12
        }
    }
}

// MARK: - MiniAppStageContainer

/// Standard main-stage layout wrapper for any MiniBox mini-app.
///
/// Provides consistent Swiss-macOS chrome:
/// - Header slot (title, optional symbol badge, optional live status dot, subtitle, trailing actions)
/// - Scrollable (with density padding) or full-bleed content slot
/// - Optional hairline-separated status footer slot
/// - Per-mini-app `accent` propagation via `\.miniAppAccent`
@MainActor
public struct MiniAppStageContainer<HeaderActions: View, Content: View, Footer: View>: View {
    @Environment(\.miniboxScale) private var metrics
    public let title: String
    public let subtitle: String?
    public let symbolName: String?
    public let statusColor: Color?
    public let statusHelp: String?
    public let accent: Color
    public let density: MiniAppContentDensity
    public let scrollable: Bool
    public let showsHeaderDivider: Bool

    private let hasFooter: Bool
    private let actions: HeaderActions
    private let content: Content
    private let footer: Footer

    public init(
        title: String,
        subtitle: String? = nil,
        symbolName: String? = nil,
        statusColor: Color? = nil,
        statusHelp: String? = nil,
        accent: Color = MiniBoxTheme.vermilion,
        density: MiniAppContentDensity = .regular,
        scrollable: Bool = true,
        showsHeaderDivider: Bool = false,
        @ViewBuilder actions: () -> HeaderActions,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.statusColor = statusColor
        self.statusHelp = statusHelp
        self.accent = accent
        self.density = density
        self.scrollable = scrollable
        self.showsHeaderDivider = showsHeaderDivider
        self.hasFooter = Footer.self != EmptyView.self
        self.actions = actions()
        self.content = content()
        self.footer = footer()
    }

    public init(
        title: String,
        subtitle: String? = nil,
        symbolName: String? = nil,
        statusColor: Color? = nil,
        statusHelp: String? = nil,
        accent: Color = MiniBoxTheme.vermilion,
        density: MiniAppContentDensity = .regular,
        scrollable: Bool = true,
        showsHeaderDivider: Bool = false,
        @ViewBuilder actions: () -> HeaderActions,
        @ViewBuilder content: () -> Content
    ) where Footer == EmptyView {
        self.init(
            title: title,
            subtitle: subtitle,
            symbolName: symbolName,
            statusColor: statusColor,
            statusHelp: statusHelp,
            accent: accent,
            density: density,
            scrollable: scrollable,
            showsHeaderDivider: showsHeaderDivider,
            actions: actions,
            content: content,
            footer: { EmptyView() }
        )
    }

    public init(
        title: String,
        subtitle: String? = nil,
        symbolName: String? = nil,
        statusColor: Color? = nil,
        statusHelp: String? = nil,
        accent: Color = MiniBoxTheme.vermilion,
        density: MiniAppContentDensity = .regular,
        scrollable: Bool = true,
        showsHeaderDivider: Bool = false,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) where HeaderActions == EmptyView {
        self.init(
            title: title,
            subtitle: subtitle,
            symbolName: symbolName,
            statusColor: statusColor,
            statusHelp: statusHelp,
            accent: accent,
            density: density,
            scrollable: scrollable,
            showsHeaderDivider: showsHeaderDivider,
            actions: { EmptyView() },
            content: content,
            footer: footer
        )
    }

    public init(
        title: String,
        subtitle: String? = nil,
        symbolName: String? = nil,
        statusColor: Color? = nil,
        statusHelp: String? = nil,
        accent: Color = MiniBoxTheme.vermilion,
        density: MiniAppContentDensity = .regular,
        scrollable: Bool = true,
        showsHeaderDivider: Bool = false,
        @ViewBuilder content: () -> Content
    ) where HeaderActions == EmptyView, Footer == EmptyView {
        self.init(
            title: title,
            subtitle: subtitle,
            symbolName: symbolName,
            statusColor: statusColor,
            statusHelp: statusHelp,
            accent: accent,
            density: density,
            scrollable: scrollable,
            showsHeaderDivider: showsHeaderDivider,
            actions: { EmptyView() },
            content: content,
            footer: { EmptyView() }
        )
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerView

            if showsHeaderDivider {
                Rectangle()
                    .fill(MiniBoxTheme.hairline)
                    .frame(height: 1)
            }

            if scrollable {
                ScrollView {
                    VStack(alignment: .leading, spacing: metrics.space(density.sectionSpacing)) {
                        content
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, metrics.space(density.horizontalPadding))
                    .padding(.top, showsHeaderDivider ? density.contentTopPadding : 4)
                    .padding(.bottom, metrics.space(density.contentBottomPadding))
                }
            } else {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if hasFooter {
                Rectangle()
                    .fill(MiniBoxTheme.hairline)
                    .frame(height: 1)

                footer
                    .padding(.horizontal, metrics.space(density.horizontalPadding))
                    .padding(.vertical, metrics.space(density.footerVerticalPadding))
                    .background(MiniBoxTheme.subtleFill.opacity(0.45))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MiniBoxTheme.canvasBackground)
        .environment(\.miniAppAccent, accent)
    }

    private var headerView: some View {
        let layout = metrics.text > 1.35 ? AnyLayout(VStackLayout(alignment: .leading, spacing: metrics.space(8)))
                                         : AnyLayout(HStackLayout(alignment: .center, spacing: metrics.space(14)))
        return layout {
            if let symbolName {
                ZStack {
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM + 1, style: .continuous)
                        .fill(accent.opacity(0.13))
                        .overlay(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM + 1, style: .continuous)
                                .strokeBorder(accent.opacity(0.24), lineWidth: 0.75)
                        )
                    Image(systemName: symbolName)
                        .font(.system(size: metrics.icon(density == .compact ? 13 : 15), weight: .semibold))
                        .foregroundStyle(accent)
                }
                .frame(width: metrics.icon(density == .compact ? 28 : 34), height: metrics.icon(density == .compact ? 28 : 34))
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(metrics.font(density == .compact ? 16 : 21, weight: .bold))
                        .tracking(density == .compact ? -0.25 : -0.45)
                        .fixedSize(horizontal: false, vertical: true)

                    if let statusColor {
                        statusIndicator(color: statusColor, helpText: statusHelp)
                    }
                }

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(metrics.font(12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)

            if metrics.text > 1.35 {
                ScrollView(.horizontal, showsIndicators: false) { actions }.fixedSize(horizontal: false, vertical: true)
            } else {
                Spacer(minLength: 16)
                actions.fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, metrics.space(density.horizontalPadding))
        .padding(.top, metrics.space(density.headerTopPadding))
        .padding(.bottom, metrics.space(density.headerBottomPadding))
    }

    @ViewBuilder
    private func statusIndicator(color: Color, helpText: String?) -> some View {
        let dot = ZStack {
            Circle()
                .fill(color.opacity(0.24))
                .frame(width: 13, height: 13)
            Circle()
                .fill(color)
                .frame(width: 6.5, height: 6.5)
        }
        if let helpText {
            dot.help(helpText)
        } else {
            dot
        }
    }
}

// MARK: - MiniAppSectionHeader

/// Tracked uppercase micro-header with optional monospaced count badge and trailing action slot.
@MainActor
public struct MiniAppSectionHeader<Trailing: View>: View {
    @Environment(\.miniboxScale) private var metrics
    public let title: String
    public let count: Int?
    private let trailing: Trailing

    public init(
        _ title: String,
        count: Int? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.count = count
        self.trailing = trailing()
    }

    public init(
        _ title: String,
        count: Int? = nil
    ) where Trailing == EmptyView {
        self.title = title
        self.count = count
        self.trailing = EmptyView()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 7) {
            Text(title)
                .miniBoxSectionLabelStyle()

            if let count {
                Text("\(count)")
                    .font(metrics.font(10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1)
                    .background(
                        Capsule(style: .continuous)
                            .fill(MiniBoxTheme.subtleFill)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.6)
                    )
            }

            Spacer(minLength: 8)

            trailing
        }
    }
}

// MARK: - MiniAppSurface

/// Refined hairline-bordered elevated surface that adapts cleanly to macOS Light & Dark appearances.
@MainActor
public struct MiniAppSurface<Content: View>: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.miniAppAccent) private var envAccent

    public let cornerRadius: CGFloat
    public let padding: CGFloat?
    public let elevated: Bool
    public let highlighted: Bool
    public let accent: Color?
    private let content: Content

    public init(
        cornerRadius: CGFloat = MiniBoxTheme.radiusMD,
        padding: CGFloat? = nil,
        elevated: Bool = false,
        highlighted: Bool = false,
        accent: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.elevated = elevated
        self.highlighted = highlighted
        self.accent = accent
        self.content = content()
    }

    private var resolvedAccent: Color {
        accent ?? envAccent
    }

    private var fillColor: Color {
        if highlighted {
            return resolvedAccent.opacity(colorScheme == .dark ? 0.11 : 0.075)
        }
        if colorScheme == .dark {
            return Color.white.opacity(elevated ? 0.055 : 0.036)
        } else {
            return elevated ? Color(nsColor: .controlBackgroundColor) : Color.primary.opacity(0.032)
        }
    }

    private var borderColor: Color {
        if highlighted {
            return resolvedAccent.opacity(colorScheme == .dark ? 0.75 : 0.65)
        }
        return colorScheme == .dark ? Color.white.opacity(elevated ? 0.12 : 0.085) : MiniBoxTheme.hairline
    }

    public var body: some View {
        Group {
            if let padding {
                content.padding(metrics.space(padding))
            } else {
                content
            }
        }
        .background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(fillColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(borderColor, lineWidth: highlighted ? 1.25 : 0.8)
        )
        .shadow(
            color: Color.black.opacity(elevated ? (colorScheme == .dark ? 0.24 : 0.06) : 0),
            radius: elevated ? 6 : 0,
            y: elevated ? 2 : 0
        )
    }
}

// MARK: - MiniAppActionButton

public enum MiniAppButtonVariant: Sendable {
    case primary
    case secondary
    case ghost
    case destructive
}

public enum MiniAppButtonSize: Sendable {
    case regular
    case compact
}

/// Studio-grade action button with crisp hover & press states, optional leading SF Symbol,
/// and optional inline keycap badge. Automatically inherits `\.miniAppAccent` when `accent` is nil.
@MainActor
public struct MiniAppActionButton: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.miniAppAccent) private var envAccent
    @Environment(\.colorScheme) private var colorScheme

    public let title: String
    public let symbolName: String?
    public let keycap: String?
    public let variant: MiniAppButtonVariant
    public let size: MiniAppButtonSize
    public let accent: Color?
    public let fullWidth: Bool
    public let isDisabled: Bool
    public let action: @MainActor () -> Void

    @State private var isHovering = false

    public init(
        _ title: String,
        symbolName: String? = nil,
        keycap: String? = nil,
        variant: MiniAppButtonVariant = .secondary,
        size: MiniAppButtonSize = .regular,
        accent: Color? = nil,
        fullWidth: Bool = false,
        isDisabled: Bool = false,
        action: @escaping @MainActor () -> Void
    ) {
        self.title = title
        self.symbolName = symbolName
        self.keycap = keycap
        self.variant = variant
        self.size = size
        self.accent = accent
        self.fullWidth = fullWidth
        self.isDisabled = isDisabled
        self.action = action
    }

    private var resolvedAccent: Color {
        accent ?? envAccent
    }

    public var body: some View {
        let radius: CGFloat = size == .compact ? MiniBoxTheme.radiusSM - 1 : MiniBoxTheme.radiusSM
        let hPad: CGFloat = size == .compact ? 11 : 14
        let vPad: CGFloat = size == .compact ? 5.5 : 7.5

        Button(action: action) {
            HStack(spacing: size == .compact ? 5 : 6.5) {
                if let symbolName {
                    Image(systemName: symbolName)
                        .font(.system(
                            size: metrics.icon(size == .compact ? 11 : 12),
                            weight: variant == .primary ? .semibold : .medium
                        ))
                }

                Text(title)
                    .font(metrics.font(size == .compact ? 11.5 : 12, weight: variant == .primary ? .semibold : .medium))
                    .fixedSize(horizontal: false, vertical: true)

                if let keycap, !keycap.isEmpty {
                    Text(KeycapPill.spacedSymbols(keycap))
                        .font(metrics.font(size == .compact ? 9.5 : 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(keycapForeground)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(keycapBackground)
                        )
                }
            }
            .foregroundStyle(foregroundColor)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .padding(.horizontal, metrics.space(hPad))
            .padding(.vertical, metrics.space(vPad))
            .background(backgroundShape(radius: radius))
            .overlay(borderShape(radius: radius))
            .shadow(
                color: shadowColor,
                radius: variant == .primary ? (isHovering ? 8 : 5) : 0,
                y: variant == .primary ? 2 : 0
            )
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(MiniBoxTactilePressStyle())
        .fixedSize(horizontal: !fullWidth, vertical: false)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1.0)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
        }
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary:
            return .white
        case .secondary:
            return isHovering ? .primary : .primary.opacity(0.88)
        case .ghost:
            return isHovering ? .primary : .secondary
        case .destructive:
            return MiniBoxTheme.signalRed.opacity(isHovering ? 1.0 : 0.9)
        }
    }

    private var keycapForeground: Color {
        switch variant {
        case .primary: return .white.opacity(0.95)
        default: return .secondary
        }
    }

    private var keycapBackground: Color {
        switch variant {
        case .primary: return Color.white.opacity(0.20)
        default: return Color.primary.opacity(0.07)
        }
    }

    @ViewBuilder
    private func backgroundShape(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch variant {
        case .primary:
            shape.fill(MiniBoxTheme.accentGradient(for: resolvedAccent))
                .overlay(
                    shape.fill(Color.white.opacity(isHovering ? 0.09 : 0))
                )
        case .secondary:
            shape.fill(
                isHovering
                    ? MiniBoxTheme.subtleHover
                    : (colorScheme == .dark ? Color.white.opacity(0.055) : MiniBoxTheme.subtleFill)
            )
        case .ghost:
            shape.fill(isHovering ? MiniBoxTheme.subtleFill : Color.clear)
        case .destructive:
            shape.fill(MiniBoxTheme.signalRed.opacity(isHovering ? 0.14 : 0.075))
        }
    }

    @ViewBuilder
    private func borderShape(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch variant {
        case .primary:
            shape.strokeBorder(Color.white.opacity(isHovering ? 0.28 : 0.16), lineWidth: 0.75)
        case .secondary:
            shape.strokeBorder(
                isHovering ? MiniBoxTheme.hairlineStrong : MiniBoxTheme.hairline,
                lineWidth: 0.8
            )
        case .ghost:
            EmptyView()
        case .destructive:
            shape.strokeBorder(
                MiniBoxTheme.signalRed.opacity(isHovering ? 0.42 : 0.22),
                lineWidth: 0.8
            )
        }
    }

    private var shadowColor: Color {
        guard variant == .primary, !isDisabled else { return .clear }
        return resolvedAccent.opacity(isHovering ? 0.34 : 0.22)
    }
}

/// Compact square icon-only studio button with crisp hover feedback.
@MainActor
public struct MiniAppIconButton: View {
    @Environment(\.miniboxScale) private var metrics
    public let symbolName: String
    public let helpText: String?
    public let size: CGFloat
    public let tint: Color
    public let isDisabled: Bool
    public let action: @MainActor () -> Void

    @State private var isHovering = false

    public init(
        symbolName: String,
        help: String? = nil,
        size: CGFloat = 28,
        tint: Color = .primary,
        isDisabled: Bool = false,
        action: @escaping @MainActor () -> Void
    ) {
        self.symbolName = symbolName
        self.helpText = help
        self.size = size
        self.tint = tint
        self.isDisabled = isDisabled
        self.action = action
    }

    public var body: some View {
        let button = Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: metrics.icon(size * 0.43), weight: .medium))
                .foregroundStyle(isHovering ? tint : tint.opacity(0.78))
                .frame(width: metrics.icon(size), height: metrics.icon(size))
                .background(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM - 0.5, style: .continuous)
                        .fill(isHovering ? MiniBoxTheme.subtleHover : MiniBoxTheme.subtleFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM - 0.5, style: .continuous)
                        .strokeBorder(
                            isHovering ? MiniBoxTheme.hairlineStrong : MiniBoxTheme.hairline,
                            lineWidth: 0.8
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM - 0.5, style: .continuous))
        }
        .buttonStyle(MiniBoxTactilePressStyle())
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.4 : 1.0)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
        }

        if let helpText {
            button.help(helpText)
        } else {
            button
        }
    }
}

// MARK: - MiniAppFloatingCardStyle

/// Reusable macOS native translucent floating panel chrome (`VisualEffectBlur(.hudWindow)` +
/// subtle hairline + generous shadow + optional drag handle) for floating overlay mini-apps
/// such as SnapShot toolbars, pinned panels, and AI summary cards.
@MainActor
public struct MiniAppFloatingCardStyle: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    public let cornerRadius: CGFloat
    public let showsDragHandle: Bool
    public let darkChrome: Bool
    public let padding: EdgeInsets?

    public init(
        cornerRadius: CGFloat = MiniBoxTheme.radiusLG,
        showsDragHandle: Bool = true,
        darkChrome: Bool = true,
        padding: EdgeInsets? = nil
    ) {
        self.cornerRadius = cornerRadius
        self.showsDragHandle = showsDragHandle
        self.darkChrome = darkChrome
        self.padding = padding
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let usesDarkLook = darkChrome || colorScheme == .dark

        VStack(spacing: 0) {
            if showsDragHandle {
                Capsule(style: .continuous)
                    .fill(usesDarkLook ? Color.white.opacity(0.24) : Color.primary.opacity(0.18))
                    .frame(width: 34, height: 3.5)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
            }

            if let padding {
                content.padding(padding)
            } else {
                content
            }
        }
        .background(
            ZStack {
                VisualEffectBlur(
                    material: darkChrome ? .hudWindow : .popover,
                    blendingMode: .behindWindow,
                    state: .active
                )
                if darkChrome {
                    // Opaque enough that colors behind the panel never tint it.
                    MiniBoxTheme.Obsidian.glass.opacity(0.94)
                } else {
                    (colorScheme == .dark ? Color.black.opacity(0.28) : Color.white.opacity(0.45))
                }
            }
            .clipShape(shape)
        )
        .overlay {
            if darkChrome {
                shape.strokeBorder(MiniBoxTheme.Obsidian.rimGradient, lineWidth: 1 / max(displayScale, 1))
                    .allowsHitTesting(false)
            } else {
                shape
                    .strokeBorder(
                        usesDarkLook ? MiniBoxTheme.hudHairline : MiniBoxTheme.hairlineStrong,
                        lineWidth: 0.85
                    )
            }
        }
        .shadow(
            color: Color.black.opacity(usesDarkLook ? 0.44 : 0.18),
            radius: 20,
            y: 9
        )
    }
}

public extension View {
    /// Wraps a view in MiniBox's signature translucent floating card chrome.
    func miniAppFloatingCard(
        cornerRadius: CGFloat = MiniBoxTheme.radiusLG,
        showsDragHandle: Bool = true,
        darkChrome: Bool = true,
        padding: EdgeInsets? = nil
    ) -> some View {
        modifier(
            MiniAppFloatingCardStyle(
                cornerRadius: cornerRadius,
                showsDragHandle: showsDragHandle,
                darkChrome: darkChrome,
                padding: padding
            )
        )
    }
}

// MARK: - Tactile Press ButtonStyle

private struct MiniBoxTactilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(MiniBoxTheme.pressAnimation, value: configuration.isPressed)
    }
}

// MARK: - MiniAppTabBar (Dedicated Studio Sub-Navigation Bar)

public struct MiniAppTabItem<Tab: Hashable>: Identifiable {
    public let tab: Tab
    public let title: String
    public let symbolName: String?
    public let badge: String?

    public var id: Tab { tab }

    public init(
        _ tab: Tab,
        title: String,
        symbolName: String? = nil,
        badge: String? = nil
    ) {
        self.tab = tab
        self.title = title
        self.symbolName = symbolName
        self.badge = badge
    }
}

/// Clean full-width macOS studio tab strip that sits below a `MiniAppStageContainer` header divider,
/// keeping the stage header uncluttered and giving every tab generous breathing room.
@MainActor
public struct MiniAppTabBar<Tab: Hashable>: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.miniAppAccent) private var envAccent

    @Binding public var selection: Tab
    public let items: [MiniAppTabItem<Tab>]
    public let accent: Color?
    public let horizontalPadding: CGFloat

    @State private var hoveredTab: Tab?

    public init(
        selection: Binding<Tab>,
        items: [MiniAppTabItem<Tab>],
        accent: Color? = nil,
        horizontalPadding: CGFloat = 24
    ) {
        self._selection = selection
        self.items = items
        self.accent = accent
        self.horizontalPadding = horizontalPadding
    }

    private var resolvedAccent: Color {
        accent ?? envAccent
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items) { item in
                        let isSelected = selection == item.tab
                        let isHovered = hoveredTab == item.tab

                        Button {
                            withAnimation(MiniBoxTheme.hoverAnimation) {
                                selection = item.tab
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if let symbolName = item.symbolName {
                                    Image(systemName: symbolName)
                                        .font(metrics.font(11, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? resolvedAccent : .secondary)
                                }

                                Text(item.title)
                                    .font(metrics.font(12, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? .primary : .secondary)
                                    .lineLimit(1)

                                if let badge = item.badge, !badge.isEmpty {
                                    Text(badge)
                                        .font(metrics.font(10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(isSelected ? resolvedAccent : .secondary)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1)
                                        .background(
                                            Capsule().fill(
                                                isSelected
                                                    ? resolvedAccent.opacity(0.16)
                                                    : MiniBoxTheme.subtleFill
                                            )
                                        )
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                    .fill(
                                        isSelected
                                            ? resolvedAccent.opacity(0.13)
                                            : (isHovered ? MiniBoxTheme.subtleHover : Color.clear)
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? resolvedAccent.opacity(0.32) : Color.clear,
                                        lineWidth: 0.75
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .fixedSize(horizontal: true, vertical: false)
                        .onHover { hovering in
                            withAnimation(MiniBoxTheme.hoverAnimation) {
                                hoveredTab = hovering ? item.tab : (hoveredTab == item.tab ? nil : hoveredTab)
                            }
                        }
                    }
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, 9)
            }
            .background(MiniBoxTheme.subtleFill.opacity(0.35))

            Rectangle()
                .fill(MiniBoxTheme.hairline)
                .frame(height: 1)
        }
    }
}
