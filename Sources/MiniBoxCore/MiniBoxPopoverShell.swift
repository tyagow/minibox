import AppKit
import SwiftUI

public enum MiniBoxPopoverSize: CGFloat, Sendable {
    case compact = 340, standard = 440, studio = 520

    public func width(for metrics: MiniBoxScaleMetrics) -> CGFloat {
        // Leave room for controls and padding even at the smallest text size.
        min(rawValue + 100, rawValue * (1 + (metrics.text - 1) / 2))
    }
}

private struct MiniBoxPopoverHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

public struct MiniBoxPopoverShell<Content: View>: View {
    @Environment(\.miniboxScale) private var metrics
    private let size: MiniBoxPopoverSize
    private let fill: AnyShapeStyle?
    private let content: Content
    @State private var measuredHeight: CGFloat = 0
    @State private var screenSize: CGSize?

    /// Leave `fill` out: the popover glass follows the app-wide transparency (`MiniBoxGlassBackdrop`).
    public init(size: MiniBoxPopoverSize, fill: AnyShapeStyle? = nil,
                @ViewBuilder content: () -> Content) {
        self.fill = fill
        self.size = size
        self.content = content()
    }

    public var body: some View {
        let screen = screenSize ?? NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let width = min(size.width(for: metrics), screen.width - 48)
        let limit = min(640, max(120, screen.height - 160))
        let fittedHeight = measuredHeight > 0 ? min(measuredHeight, limit) : nil

        ScrollView(.vertical, showsIndicators: measuredHeight > limit + 1) {
            VStack(alignment: .leading, spacing: metrics.space(14)) {
                content
            }
            .padding(metrics.space(18))
            .frame(width: width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: MiniBoxPopoverHeightKey.self, value: ceil(geo.size.height))
                }
            )
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: width)
        .frame(height: fittedHeight)
        .frame(maxHeight: limit)
        .background(PopoverScreen(size: $screenSize))
        .onPreferenceChange(MiniBoxPopoverHeightKey.self) { height in
            if abs(height - measuredHeight) > 1 {
                measuredHeight = height
            }
        }
        .font(metrics.font(.body))
        .foregroundStyle(.primary)
        // A button without its own style is a drawn push button that grows with the text (the AppKit one keeps 13 pt).
        .buttonStyle(.miniBoxSecondary)
        .background { if let fill { Rectangle().fill(fill) } else { MiniBoxGlassBackdrop(.popover) } }
        .environment(\.miniboxIsGlassShell, true)
        .preferredColorScheme(.dark)
    }
}

public extension View {
    /// The one popover glass for a popover that does not use `MiniBoxPopoverShell`: the Radar popover fill,
    /// pearl ink and glass cards inside (docs/DESIGN_SYSTEM.md §6.4).
    func miniBoxPopoverGlass() -> some View {
        foregroundStyle(MiniBoxTheme.VetoGlass.primary)
            .environment(\.miniboxIsGlassShell, true)
            .background { MiniBoxGlassBackdrop(.popover) }
            .environment(\.colorScheme, .dark)
    }
}

// The popover can be on a different display from the app's key window.
private struct PopoverScreen: NSViewRepresentable {
    @Binding var size: CGSize?

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { [weak view] in
            if let visible = view?.window?.screen?.visibleFrame.size, visible != size { size = visible }
        }
    }
}

public struct MiniBoxPopoverHeader: View {
    @Environment(\.miniboxScale) private var metrics
    private let icon: String
    private let accent: Color
    private let title: String
    private let subtitle: String
    private let badge: String?

    public init(icon: String, accent: Color, title: String, subtitle: String, badge: String? = nil) {
        self.icon = icon
        self.accent = accent
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
    }

    public var body: some View {
        HStack(spacing: metrics.space(11)) {
            Image(systemName: icon)
                .font(metrics.font(17, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: metrics.controlHeight(38), height: metrics.controlHeight(38))
                .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: metrics.corner(11)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: metrics.space(3)) {
                Text(title).font(metrics.font(16, weight: .bold))
                Text(subtitle).font(metrics.font(.callout)).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let badge {
                Text(badge).font(metrics.font(11, weight: .semibold)).monospacedDigit()
                    .padding(.horizontal, metrics.space(9)).padding(.vertical, metrics.space(5))
                    .background(accent.opacity(0.22), in: Capsule())
                    .fixedSize()
            }
        }
    }
}

public struct MiniBoxPopoverSection<Trailing: View, Content: View>: View {
    @Environment(\.miniboxScale) private var metrics
    private let title: String
    private let trailing: Trailing
    private let content: Content

    public init(title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() },
                @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            HStack(spacing: metrics.space(8)) {
                Text(title.uppercased()).font(metrics.font(10.5, weight: .semibold))
                    .tracking(0.8).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                trailing
            }
            content
        }
    }
}

public struct MiniBoxPopoverCard<Content: View>: View {
    @Environment(\.miniboxScale) private var metrics
    private let isSelected: Bool
    private let accent: Color
    private let content: Content

    public init(isSelected: Bool = false, accent: Color = .accentColor, @ViewBuilder content: () -> Content) {
        self.isSelected = isSelected
        self.accent = accent
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(11), style: .continuous)
        content
            .background(isSelected ? accent.opacity(0.17) : MiniBoxTheme.subtleHover, in: shape)
            .overlay(shape.strokeBorder(isSelected ? accent : MiniBoxTheme.hairline, lineWidth: 1))
            .contentShape(shape)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

public struct MiniBoxPopoverSegment: View {
    @Environment(\.miniboxScale) private var metrics
    private let title: String
    private let selected: Bool
    private let accent: Color
    private let action: () -> Void

    public init(_ title: String, selected: Bool, accent: Color, action: @escaping () -> Void) {
        self.title = title
        self.selected = selected
        self.accent = accent
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(title).font(metrics.font(12, weight: .semibold))
                .foregroundStyle(.primary.opacity(selected ? 1 : 0.76))
                .fixedSize()
                .padding(.horizontal, metrics.space(7))
                .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(32))
                .background(selected ? accent.opacity(0.42) : MiniBoxTheme.subtleHover, in: Capsule())
                .overlay(Capsule(style: .circular).strokeBorder(selected ? accent : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

public struct MiniBoxPopoverFooter<Content: View>: View {
    @Environment(\.miniboxScale) private var metrics
    private let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        VStack(spacing: metrics.space(12)) {
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: metrics.space(12)) { content }
                VStack(spacing: metrics.space(8)) { content }.fixedSize(horizontal: false, vertical: true)
            }
            .font(metrics.font(12, weight: .semibold))
        }
    }
}
