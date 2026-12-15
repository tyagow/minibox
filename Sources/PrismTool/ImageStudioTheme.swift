import AppKit
import MiniBoxCore
import SwiftUI

// MARK: - Palette

/// The dusk glass of the Estúdio, in the Radar's cool slate blue (its glass tint and cards sit near hue 215°):
/// a blue dusk sky with a faint warm horizon, layered glass panels, large radii and thin luminous rims.
/// The violet accent is the one Chat uses. Text colors pass WCAG 4.5:1 on every panel and on the sky.
enum StudioDusk {
    // Sky
    static let skyTopSRGB = MiniBoxTheme.SRGB(r: 0.176, g: 0.282, b: 0.431)      // #2D486E
    static let skyMidSRGB = MiniBoxTheme.SRGB(r: 0.137, g: 0.220, b: 0.341)      // #233857
    static let skyLowSRGB = MiniBoxTheme.SRGB(r: 0.102, g: 0.161, b: 0.251)      // #1A2940
    static let horizonSRGB = MiniBoxTheme.SRGB(r: 1.0, g: 0.62, b: 0.46)         // warm glow
    static let hazeSRGB = MiniBoxTheme.SRGB(r: 0.55, g: 0.72, b: 0.95)           // cool light, high on the left
    static let ridgeSRGB = MiniBoxTheme.SRGB(r: 0.051, g: 0.086, b: 0.141)

    // Glass, as composited on the sky. The fills are nearly opaque so text never depends on what is behind.
    static let panelTopSRGB = MiniBoxTheme.SRGB(r: 0.145, g: 0.200, b: 0.290)    // #253349
    static let panelSRGB = MiniBoxTheme.SRGB(r: 0.094, g: 0.133, b: 0.200)       // #182233
    static let insetSRGB = MiniBoxTheme.SRGB(r: 0.063, g: 0.090, b: 0.141)       // #101724

    // Ink
    static let inkSRGB = MiniBoxTheme.SRGB(r: 1, g: 1, b: 1)
    static let mutedSRGB = MiniBoxTheme.SRGB(r: 0.88, g: 0.90, b: 0.97)
    static let faintSRGB = MiniBoxTheme.SRGB(r: 0.76, g: 0.80, b: 0.90)
    static let accentSRGB = MiniBoxTheme.PlaceAccent.chat                       // Chat violet, #BBAAFF
    static let pearlSRGB = MiniBoxTheme.SRGB(r: 0.95, g: 0.96, b: 0.99)
    static let pearlInkSRGB = MiniBoxTheme.SRGB(r: 0.047, g: 0.063, b: 0.137)
    static let starSRGB = MiniBoxTheme.SRGB(r: 1, g: 0.80, b: 0.38)
    static let dangerSRGB = MiniBoxTheme.SRGB(r: 1, g: 0.60, b: 0.62)

    static let ink = inkSRGB.color
    static let muted = mutedSRGB.color
    static let faint = faintSRGB.color
    static let accent = accentSRGB.color
    static let pearl = pearlSRGB.color
    static let pearlInk = pearlInkSRGB.color
    static let star = starSRGB.color
    static let danger = dangerSRGB.color
    static let coral = Color(red: 1, green: 0.50, blue: 0.46)
    static let green = MiniBoxTheme.signalGreen
    static let amber = MiniBoxTheme.signalAmber

    static let panel = LinearGradient(colors: [panelTopSRGB.color.opacity(0.94), panelSRGB.color.opacity(0.92)],
                                      startPoint: .top, endPoint: .bottom)
    static let inset = insetSRGB.color.opacity(0.72)
    static let hover = Color.white.opacity(0.10)
    static let ghost = Color.white.opacity(0.07)
    static let hairline = Color.white.opacity(0.10)

    /// The rim of glass: bright along the top, nearly gone at the bottom.
    static var rim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom)
    }

    /// Radii: never below 12 on a panel, a button or a picture.
    static let panelRadius: CGFloat = 22
    static let cardRadius: CGFloat = 16
    static let thumbRadius: CGFloat = 12

    /// Springs for selection, hover and the sidebar. Reduce Motion gets a short fade instead.
    /// The Estúdio's motion from the shared tokens: settle, or a short fade under Reduce Motion.
    static func motion(_ reduceMotion: Bool) -> Animation {
        reduceMotion ? MiniBoxTheme.Motion.fade : MiniBoxTheme.Motion.settle
    }

    static func spring(_ reduceMotion: Bool, response: Double = 0.36) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: response, dampingFraction: 0.84)
    }
}

// MARK: - Backdrop

/// The dusk sky behind the Estúdio: gradient, warm horizon, two soft ridges. The main window paints it behind its bar too.
public struct ImageStudioBackdrop: View {
    public init() {}

    public var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(stops: [.init(color: StudioDusk.skyTopSRGB.color, location: 0),
                                       .init(color: StudioDusk.skyMidSRGB.color, location: 0.55),
                                       .init(color: StudioDusk.skyLowSRGB.color, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                // A faint warm horizon low on the right, a cool haze high on the left.
                RadialGradient(colors: [StudioDusk.horizonSRGB.color.opacity(0.16), StudioDusk.horizonSRGB.color.opacity(0)],
                               center: UnitPoint(x: 0.82, y: 0.92), startRadius: 0, endRadius: max(size.width, size.height) * 0.55)
                RadialGradient(colors: [StudioDusk.hazeSRGB.color.opacity(0.12), StudioDusk.hazeSRGB.color.opacity(0)],
                               center: UnitPoint(x: 0.12, y: 0.05), startRadius: 0, endRadius: max(size.width, size.height) * 0.6)
                ridge(size, height: 0.30, phase: 0.3).fill(StudioDusk.ridgeSRGB.color.opacity(0.38)).blur(radius: 18)
                ridge(size, height: 0.18, phase: 1.7).fill(StudioDusk.ridgeSRGB.color.opacity(0.55)).blur(radius: 10)
            }
            .frame(width: size.width, height: size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A soft mountain line across the bottom, `height` as a share of the window.
    private func ridge(_ size: CGSize, height: CGFloat, phase: CGFloat) -> Path {
        var path = Path()
        let base = size.height * (1 - height)
        path.move(to: CGPoint(x: 0, y: size.height))
        path.addLine(to: CGPoint(x: 0, y: base))
        let steps = 48
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let wave = sin(t * 5.3 + phase) * 0.45 + sin(t * 11.7 + phase * 2) * 0.22 + sin(t * 2.1 + phase) * 0.33
            path.addLine(to: CGPoint(x: t * size.width, y: base - wave * size.height * height * 0.42))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        return path
    }
}

// MARK: - Glass

/// A layered glass panel: the dusk fill, a soft material, the luminous rim and a soft shadow.
struct StudioGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var shadow: Double = 0.34

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                    shape.fill(StudioDusk.panel)
                }
                .shadow(color: .black.opacity(shadow), radius: 22, y: 10)
            }
            .overlay(shape.strokeBorder(StudioDusk.rim, lineWidth: 0.75))
    }
}

extension View {
    func studioGlass<S: InsettableShape>(_ shape: S, shadow: Double = 0.34) -> some View {
        modifier(StudioGlass(shape: shape, shadow: shadow))
    }

    func studioPanel(radius: CGFloat = StudioDusk.panelRadius) -> some View {
        studioGlass(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

// MARK: - Buttons

/// A round tool icon with a name in a tooltip: hover lifts it, on fills it with the accent.
struct StudioToolButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    let symbol: String
    let name: String
    var shortcut: String? = nil
    var tooltipSide: Edge = .leading
    var isOn = false
    var tint: Color = StudioDusk.accent
    var size: CGFloat = 34
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.41, weight: .semibold))
                .foregroundStyle(isOn ? tint : isHovering ? StudioDusk.ink : StudioDusk.muted)
                .frame(width: size, height: size)
                .background(Circle().fill(isOn ? tint.opacity(0.22) : isHovering ? StudioDusk.hover : StudioDusk.ghost))
                .overlay(Circle().strokeBorder(isOn ? tint.opacity(0.6) : Color.white.opacity(isHovering ? 0.18 : 0.06), lineWidth: 0.75))
                .shadow(color: isOn ? tint.opacity(0.45) : .clear, radius: 8)
                .scaleEffect(isHovering && isEnabled && !reduceMotion ? 1.06 : 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { isHovering = $0 }
        .animation(StudioDusk.spring(reduceMotion, response: 0.26), value: isHovering)
        .animation(StudioDusk.spring(reduceMotion, response: 0.3), value: isOn)
        .miniBoxIconLabel(name: name, shortcut: shortcut, side: tooltipSide)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A choice among a few (a format, a size): words only, on the drawn segment face. The chosen one is the secondary
/// action fill with a lit rim, never a white blob; corners are `Radius.control`, the height grows with the text.
struct StudioChip: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    var isOn = false
    var height: CGFloat = 28
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        let token = MiniBoxTheme.actionToken(for: .secondary)
        let radius = MiniBoxTheme.Radius.control * metrics.text
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Button(action: action) {
            Text(title).font(metrics.font(12, weight: isOn ? .semibold : .medium)).lineLimit(1)
                .fixedSize()
                .foregroundStyle(isOn ? token.foregroundColor : isHovering ? StudioDusk.ink : StudioDusk.muted)
                .padding(.horizontal, 10 * metrics.text)
                .frame(minHeight: height * metrics.text)
                .background(shape.fill(isOn ? AnyShapeStyle(token.backgroundColor) : AnyShapeStyle(isHovering ? StudioDusk.hover : StudioDusk.ghost)))
                .overlay(shape.strokeBorder(isOn ? MiniBoxTheme.Obsidian.lineStrong : StudioDusk.hairline, lineWidth: 0.75))
                .miniBoxFocusRing(cornerRadius: radius)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// An icon tool beside text buttons (the inspector, the version strip): the drawn push button face
/// (`.miniBoxSecondary`, `Radius.control`), square, as tall as a large push button (30 pt at 1.0×), with its name
/// and shortcut on hover. On shows the glyph in the accent.
struct StudioIconButton: View {
    @Environment(\.miniboxScale) private var metrics
    let symbol: String
    let name: String
    var shortcut: String? = nil
    var side: Edge = .bottom
    var isOn = false
    var tint: Color = StudioDusk.accent
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(metrics.iconFont(12.5, weight: .semibold))
                .foregroundStyle(isOn ? tint : StudioDusk.ink)
                // The large push button pads 14 pt on each side: a 2 pt frame makes it exactly as wide as tall.
                .frame(width: 2 * metrics.text)
        }
        .buttonStyle(.miniBoxSecondary)
        .controlSize(.large)
        .miniBoxIconLabel(name: name, shortcut: shortcut, side: side)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A pill that names a choice and opens it: "Gemini 3 Pro ⌄".
struct StudioMenuPill: View {
    @Environment(\.miniboxScale) private var metrics
    let title: String
    var dot: Color?
    let name: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        let radius = MiniBoxTheme.Radius.control * metrics.text
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
                Text(title).font(metrics.font(12, weight: .medium)).lineLimit(1)
                Image(systemName: "chevron.down").font(metrics.font(8.5, weight: .bold)).foregroundStyle(StudioDusk.faint)
            }
            .fixedSize()
            .foregroundStyle(isHovering ? StudioDusk.ink : StudioDusk.muted)
            .padding(.horizontal, 10 * metrics.text)
            .frame(height: min(30 * metrics.text, 38))
            .background(shape.fill(isHovering ? StudioDusk.hover : StudioDusk.ghost))
            .overlay(shape.strokeBorder(StudioDusk.hairline, lineWidth: 0.75))
            .miniBoxFocusRing(cornerRadius: radius)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .miniBoxTooltip(name)
        .accessibilityLabel("\(name): \(title)")
    }
}

/// A row of a popover list: a check, a title, an optional line under it.
struct StudioOptionRow: View {
    @Environment(\.miniboxScale) private var metrics
    let title: String
    var detail: String?
    let isOn: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(StudioDusk.accent).opacity(isOn ? 1 : 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(metrics.font(12.5, weight: isOn ? .semibold : .medium)).foregroundStyle(StudioDusk.ink)
                    if let detail { Text(detail).font(metrics.font(11)).foregroundStyle(StudioDusk.faint).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(isHovering ? StudioDusk.hover : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A popover body in dusk glass.
struct StudioPopover<Content: View>: View {
    let title: String
    var width: CGFloat = 280
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(StudioDusk.muted)
            content()
        }
        .padding(14)
        .frame(width: width, alignment: .leading)
        .background(StudioDusk.panel)
        .environment(\.colorScheme, .dark)
    }
}

/// A thumbnail that loads off the main thread and shows a soft placeholder until then.
struct StudioThumbnail: View {
    enum Source {
        case library(ImageStudioLibrary, ImageStudioLibraryItem)
        case data(UUID, Data)
    }

    let source: Source
    let cache: ImageStudioThumbnailCache
    @State private var image: CGImage?

    private var id: UUID {
        switch source {
        case .library(_, let item): item.id
        case .data(let id, _): id
        }
    }

    var body: some View {
        let shown = image ?? cache.cached(id)
        ZStack {
            LinearGradient(colors: [StudioDusk.panelTopSRGB.color, StudioDusk.insetSRGB.color], startPoint: .top, endPoint: .bottom)
            if let shown {
                Image(decorative: shown, scale: 1).resizable().interpolation(.medium).scaledToFill()
                    .transition(.opacity)
            }
        }
        .task(id: id) {
            guard image == nil, cache.cached(id) == nil else { return }
            let loaded: CGImage? = switch source {
            case .library(let library, let item):
                await cache.load(id: item.id, imageURL: library.imageURL(item), thumbnailURL: library.thumbnailURL(item.id))
            case .data(let id, let data):
                await cache.load(id: id, data: data)
            }
            withAnimation(.easeOut(duration: 0.18)) { image = loaded }
        }
    }
}
