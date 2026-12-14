import SwiftUI

/// The one bar above a place of the main window: its name, one line about it, and its tools. All of it moves the window.
/// When the bar is too narrow the line leaves first, then the names of the buttons.
public struct MiniBoxPlaceBar<Tools: View>: View {
    nonisolated public static var height: CGFloat { 52 }
    /// Inside the glass shell the top pill already names the place, so the bar is one quiet 44 pt strip of tools.
    nonisolated public static var glassHeight: CGFloat { 44 }

    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.miniboxIsGlassShell) private var isGlass
    let symbol: String
    let name: String
    let phrase: String
    let color: Color
    let isCalling: Bool
    let onBack: (() -> Void)?
    let tools: Tools

    public init(symbol: String, name: String, phrase: String, color: Color, isCalling: Bool = false,
                onBack: (() -> Void)? = nil, @ViewBuilder tools: () -> Tools) {
        self.symbol = symbol
        self.name = name
        self.phrase = phrase
        self.color = color
        self.isCalling = isCalling
        self.onBack = onBack
        self.tools = tools()
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            row(showsPhrase: true)
            row(showsPhrase: false)
            row(showsPhrase: false).environment(\.miniboxBarIsTight, true)
        }
        .padding(.horizontal, metrics.space(16))
        .frame(maxWidth: .infinity).frame(height: metrics.controlHeight(isGlass ? Self.glassHeight : Self.height))
        .background(.miniboxPageCanvas)
        .overlay(alignment: .bottom) {
            Rectangle().fill(isGlass ? MiniBoxTheme.GlassShell.hairline : MiniBoxTheme.Obsidian.line).frame(height: 1)
        }
        .miniBoxWindowDragHandle(zoomOnDoubleClick: true)
        .environment(\.colorScheme, .dark)
    }

    private func row(showsPhrase: Bool) -> some View {
        HStack(spacing: metrics.space(10)) {
            if let onBack {
                MiniBoxBarButton(icon: "chevron.backward", "Voltar", tooltipAlignment: .bottomLeading, action: onBack)
            }
            if !isGlass {
                Image(systemName: symbol).font(.system(size: metrics.icon(15), weight: .medium)).foregroundStyle(color)
                    .symbolEffect(.bounce, value: isCalling && !reduceMotion).accessibilityHidden(true)
                Text(name).font(metrics.font(17, weight: .semibold)).tracking(-0.2)
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink).fixedSize()
                    .accessibilityAddTraits(.isHeader)
            }
            if showsPhrase || isGlass {
                Text(phrase).font(metrics.font(isGlass ? 12.5 : 13, weight: isGlass ? .medium : .regular))
                    .foregroundStyle(MiniBoxTheme.Obsidian.faint).lineLimit(1).fixedSize(horizontal: !isGlass, vertical: false)
                    .contentTransition(.numericText())
                    .accessibilityLabel(isGlass ? "\(name): \(phrase)" : phrase)
            }
            Spacer(minLength: metrics.space(8))
            tools.fixedSize()
            MiniBoxScaleButton()
                .accessibilityLabel("Tamanho do texto e dos controles")
        }
    }
}

private struct BarTooltipSide: EnvironmentKey { static let defaultValue: Edge? = nil }

public extension EnvironmentValues {
    /// A vertical strip can place its tips beside the icons, including tools provided by nested views.
    var miniBoxBarTooltipSide: Edge? {
        get { self[BarTooltipSide.self] }
        set { self[BarTooltipSide.self] = newValue }
    }
}

private struct BarIsTight: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The bar has no room for the names of its buttons.
    var miniboxBarIsTight: Bool {
        get { self[BarIsTight.self] }
        set { self[BarIsTight.self] = newValue }
    }
}

/// A named tool of a bar. It shows its name beside the icon while the bar has room for it.
public struct MiniBoxBarButton: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.miniboxBarIsTight) private var isTight
    @Environment(\.miniBoxBarTooltipSide) private var tooltipSide
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.miniboxIsGlassShell) private var isGlass
    @State private var isHovering = false
    @State private var bounces = 0
    let title: String
    let symbol: String
    let keycap: String
    let help: String
    let color: Color
    let isOn: Bool
    let isPrimary: Bool
    let isIconOnly: Bool
    let tooltipAlignment: Alignment
    let action: () -> Void

    public init(_ title: String, symbol: String, keycap: String = "", help: String = "", color: Color = MiniBoxTheme.Obsidian.ink,
                isOn: Bool = false, isPrimary: Bool = false, isIconOnly: Bool = false, tooltipAlignment: Alignment = .bottomTrailing,
                action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.keycap = keycap
        self.help = help
        self.color = color
        self.isOn = isOn
        self.isPrimary = isPrimary
        self.isIconOnly = isIconOnly
        self.tooltipAlignment = tooltipAlignment
        self.action = action
    }

    /// Keep the name available to VoiceOver and on hover at every window width.
    public init(icon symbol: String, _ title: String, keycap: String = "", color: Color = MiniBoxTheme.Obsidian.ink,
                isOn: Bool = false, tooltipAlignment: Alignment = .bottomTrailing, action: @escaping () -> Void) {
        self.init(title, symbol: symbol, keycap: keycap, color: color, isOn: isOn, isIconOnly: true,
                  tooltipAlignment: tooltipAlignment, action: action)
    }

    private var showsTitle: Bool { !isIconOnly && !isTight }
    /// An icon-only tool at rest is a ghost: muted icon, no fill, no border.
    private var isGhost: Bool { !isPrimary && !isOn && !showsTitle }
    private var ink: Color {
        if isPrimary { return MiniBoxTheme.Obsidian.darkInk }
        if isOn { return color }
        // On the glass shell idle tools rest one step quieter, so a strip of many icons stays calm.
        if isGhost { return isHovering ? MiniBoxTheme.Obsidian.ink : Self.ghostInk(isGlass: isGlass).color }
        return MiniBoxTheme.Obsidian.ink
    }
    private var fill: Color {
        if isPrimary { return color.opacity(isHovering ? 1 : 0.9) }
        if isOn { return color.opacity(isHovering ? 0.22 : 0.16) }
        if isGhost { return isHovering ? MiniBoxTheme.Obsidian.hover : .clear }
        return .white.opacity(isHovering ? 0.11 : 0.07)
    }
    private var iconSize: CGFloat { metrics.icon(showsTitle ? 13 : isGlass ? 16 : 15) }

    /// The color of an idle icon-only tool: faint on the glass shell, muted alone. Both pass 4.5:1 on their floor.
    nonisolated static func ghostInk(isGlass: Bool) -> MiniBoxTheme.SRGB {
        isGlass ? MiniBoxTheme.Obsidian.RGB.faint : MiniBoxTheme.Obsidian.RGB.muted
    }
    private var iconWeight: Font.Weight { showsTitle ? .semibold : .medium }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: metrics.space(7)) {
                Image(systemName: symbol).font(.system(size: iconSize, weight: iconWeight))
                    .symbolEffect(.bounce, value: bounces)
                if showsTitle {
                    Text(title).font(metrics.font(12.5, weight: .semibold))
                    if !keycap.isEmpty { Text(keycap).font(metrics.font(11, weight: .medium)).opacity(0.72) }
                }
            }
            .foregroundStyle(ink).lineLimit(1)
            .padding(.horizontal, showsTitle ? metrics.space(12) : 0)
            .frame(width: isIconOnly ? side : nil, height: isIconOnly ? side : nil)
            .frame(minWidth: side, minHeight: side)
            .background(fill, in: shape)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .miniBoxTooltip(helpText, side: tooltipSide ?? (tooltipAlignment.vertical == .top ? .top : .bottom))
        .accessibilityLabel(title).accessibilityAddTraits(isOn ? .isSelected : [])
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .onHover { inside in
            isHovering = inside
            if inside, !reduceMotion { bounces += 1 }
        }
    }

    var helpText: String {
        [title, help == title ? "" : help, keycap].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var side: CGFloat {
        isIconOnly ? (isGlass ? max(32, metrics.controlHeight(30)) : metrics.density.factor > 1 ? 32 : 28) : metrics.controlHeight(32)
    }
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
    }
}

/// A crisp 6-point dot that marks something new.
public struct MiniBoxUnreadDot: View {
    @Environment(\.miniboxScale) private var metrics
    let color: Color

    public init(color: Color = MiniBoxTheme.vermilion) {
        self.color = color
    }

    public var body: some View {
        Circle().fill(color)
            .frame(width: metrics.space(6), height: metrics.space(6))
            .accessibilityLabel("Nova")
    }
}

/// A 1 by 16 point line that separates groups of tools in a bar.
public struct MiniBoxBarDivider: View {
    @Environment(\.miniboxScale) private var metrics

    public init() {}

    public var body: some View {
        Rectangle().fill(MiniBoxTheme.Obsidian.line)
            .frame(width: 1, height: metrics.space(16))
            .accessibilityHidden(true)
    }
}
