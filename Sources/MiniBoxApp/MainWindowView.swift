import AppKit
import MiniBoxCore
import SwiftUI

/// One calm glass strip on top with the places as pills, and the place under it: no side rail.
struct MainWindowView<SettingsPage: View>: View {
    let navigation: MainNavigation
    let updater: MiniBoxUpdater
    let onSearch: () -> Void
    @ViewBuilder let settings: () -> SettingsPage

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let place = navigation.place
        return VStack(spacing: 0) {
            MainGlassBar(navigation: navigation, update: UpdateNotice(updater.state), onSearch: onSearch,
                         onUpdate: updater.downloadAndInstallUpdate)
            ZStack {
                page(place).id(place)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: 8).combined(with: .opacity), removal: .opacity))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        }
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.86), value: place)
        .background { MainGlassBackdrop() }
        .overlay(alignment: .top) { MainGlassPalette.specularRim.frame(height: 0.75).allowsHitTesting(false) }
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    @ViewBuilder private func page(_ place: MainPlace) -> some View {
        switch place {
        // The glass bar names the place, so the pages start with their own content.
        case .radar, .snapshot, .chat: content(place)
        case .settings: settings().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func content(_ place: MainPlace) -> some View {
        if let id = place.appID, let view = navigation.registry.app(withID: id)?.makeMainView() {
            view.environment(\.miniAppAccent, place.color).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The colors of the glass shell. Darkroom is the OLED black of the Studio; the badges keep dark ink.
enum MainGlassPalette {
    static let darkroomSRGB = MiniBoxTheme.SRGB(r: 5 / 255, g: 5 / 255, b: 7 / 255)
    static let darkInkSRGB = MiniBoxTheme.SRGB(r: 7 / 255, g: 16 / 255, b: 19 / 255)
    static let badgeCoralSRGB = MiniBoxTheme.SRGB(r: 1.0, g: 0.54, b: 0.39)
    static let badgeAmberSRGB = MiniBoxTheme.SRGB(r: 0.95, g: 0.64, b: 0.14)
    /// The quiet text of an inactive pill, on the darkroom veil.
    static let quietSRGB = MiniBoxTheme.SRGB(r: 0.66, g: 0.69, b: 0.75)

    static let darkroom = darkroomSRGB.color
    static let quiet = quietSRGB.color
    static let veilOpacity = 0.86
    static let pillFill = Color.white.opacity(0.11)
    static let hover = Color.white.opacity(0.06)
    static let hairline = Color.white.opacity(0.06)
    static let groupFill = Color.white.opacity(0.035)

    /// The 0.75 pt light on the top edge of glass, brightest in the middle.
    static var specularRim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.02), .white.opacity(0.22), .white.opacity(0.02)], startPoint: .leading, endPoint: .trailing)
    }

    /// The rim of a pill: light on top, gone at the bottom.
    static var pillRim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom)
    }

    /// Height of the glass bar: 44 pt at 100%, a little taller for large text.
    static func barHeight(_ metrics: MiniBoxScaleMetrics) -> CGFloat {
        min(56, max(44, 44 + (metrics.text - 1) * 24))
    }
}

/// Native vibrancy under the window with a darkroom veil, so the glass reads as glass and the text stays sharp.
struct MainGlassBackdrop: View {
    var body: some View {
        ZStack {
            GlassVibrancy(material: .underWindowBackground)
            MainGlassPalette.darkroom.opacity(MainGlassPalette.veilOpacity)
        }
        .ignoresSafeArea()
    }
}

struct GlassVibrancy: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) { view.material = material }
}

/// The 44 pt glass strip: the window buttons, the places as pills, then search, update and settings.
struct MainGlassBar: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let navigation: MainNavigation
    let update: UpdateNotice?
    let onSearch: () -> Void
    let onUpdate: () -> Void
    @Namespace private var glide

    /// Room for the close, minimize and zoom buttons of the window.
    static let trafficLightsWidth: CGFloat = 78

    var body: some View {
        HStack(spacing: metrics.space(10)) {
            Color.clear.frame(width: Self.trafficLightsWidth, height: 1)
            pills
            Spacer(minLength: metrics.space(12))
            HStack(spacing: metrics.space(4)) {
                if let update {
                    GlassUpdatePill(update: update, action: onUpdate)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
                GlassGhostButton(symbol: "magnifyingglass", name: "Buscar", help: "Buscar em tudo · ⌘K", action: onSearch)
                GlassGhostButton(symbol: MainPlace.settings.symbol, name: MainPlace.settings.name,
                                 help: settingsHelp, dot: navigation.count(.settings) > 0 ? MainGlassPalette.badgeAmberSRGB.color : nil,
                                 isOn: navigation.place == .settings) { navigation.open(.settings) }
            }
        }
        .padding(.trailing, metrics.space(12))
        .frame(height: MainGlassPalette.barHeight(metrics))
        .frame(maxWidth: .infinity)
        .background(MainGlassPalette.groupFill)
        .background(TrafficLightAnchor(height: MainGlassPalette.barHeight(metrics)))
        .overlay(alignment: .bottom) { Rectangle().fill(MainGlassPalette.hairline).frame(height: 1) }
        .miniBoxWindowDragHandle(zoomOnDoubleClick: true)
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80), value: navigation.place)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.72), value: update)
    }

    private var settingsHelp: String {
        let problems = navigation.count(.settings)
        return problems == 0 ? "Ajustes · ⌘," : "Ajustes: \(problems) para resolver · ⌘,"
    }

    /// One glass capsule with a pill for each place that has an app. A new place (Replay) is one more case of `MainPlace`.
    private var pills: some View {
        HStack(spacing: 2) {
            ForEach(navigation.tools) { place in
                GlassPlacePill(place: place, count: navigation.count(place), isOn: navigation.place == place, glide: glide) {
                    navigation.open(place)
                }
            }
        }
        .padding(3)
        .background(MainGlassPalette.groupFill, in: Capsule())
        .overlay(Capsule().strokeBorder(MainGlassPalette.hairline, lineWidth: 0.75))
    }
}

/// Tells the window how tall the bar is, so its close, minimize and zoom buttons stay centered on it.
private struct TrafficLightAnchor: NSViewRepresentable {
    let height: CGFloat

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let height = height
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window { MainWindowController.setBarHeight(height, for: window) }
        }
    }
}

private struct GlassPlacePill: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let place: MainPlace
    let count: Int
    let isOn: Bool
    let glide: Namespace.ID
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: metrics.space(6)) {
                Text(place.name)
                    .font(metrics.font(12.5, weight: isOn ? .semibold : .medium)).lineLimit(1)
                    .foregroundStyle(isOn ? MiniBoxTheme.Obsidian.ink : isHovering ? MiniBoxTheme.Obsidian.muted : MainGlassPalette.quiet)
                if count > 0 { badge.transition(.scale.combined(with: .opacity)) }
            }
            .padding(.horizontal, metrics.space(12))
            .frame(minHeight: metrics.controlHeight(28))
            .background { background }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("\(place.name): \(words) · \(place.shortcutLabel)")
        .accessibilityLabel(count == 0 ? place.name : "\(place.name), \(count)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.6), value: count)
    }

    private var words: String {
        count == 0 ? place.phrase : place == .radar ? "\(count) esperam você" : "\(count) para resolver"
    }

    private var badge: some View {
        Text(count > 99 ? "99+" : "\(count)").font(metrics.font(10.5, weight: .bold)).monospacedDigit()
            .foregroundStyle(MainGlassPalette.darkInkSRGB.color).contentTransition(.numericText())
            .padding(.horizontal, metrics.space(5)).frame(minWidth: 16 * metrics.text, minHeight: 16 * metrics.text)
            .background(MainGlassPalette.badgeCoralSRGB.color, in: Capsule())
            .fixedSize()
    }

    @ViewBuilder private var background: some View {
        if isOn {
            Capsule().fill(MainGlassPalette.pillFill)
                .overlay(Capsule().strokeBorder(MainGlassPalette.pillRim, lineWidth: 0.75))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                .matchedGeometryEffect(id: "place", in: glide)
        } else if isHovering {
            Capsule().fill(MainGlassPalette.hover)
        }
    }
}

/// A quiet icon with no box. It lights on hover; a dot says that something needs a look.
private struct GlassGhostButton: View {
    @Environment(\.miniboxScale) private var metrics
    let symbol: String
    let name: String
    let help: String
    var dot: Color?
    var isOn = false
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: metrics.icon(14), weight: .medium))
                .foregroundStyle(isOn || isHovering ? MiniBoxTheme.Obsidian.ink : MainGlassPalette.quiet)
                .frame(width: metrics.controlHeight(30), height: metrics.controlHeight(30))
                .background(Circle().fill(isOn ? MainGlassPalette.pillFill : isHovering ? MainGlassPalette.hover : .clear))
                .overlay(alignment: .topTrailing) {
                    if let dot {
                        Circle().fill(dot).frame(width: 7, height: 7)
                            .overlay(Circle().strokeBorder(MainGlassPalette.darkroom, lineWidth: 1.5)).offset(x: -4, y: 5)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(dot == nil ? name : "\(name), precisa de atenção")
        .onHover { isHovering = $0 }
    }
}

private struct GlassUpdatePill: View {
    @Environment(\.miniboxScale) private var metrics
    let update: UpdateNotice
    let action: () -> Void

    var body: some View {
        let positive = MiniBoxTheme.actionToken(for: .positive)
        Button(action: action) {
            Label(update.title, systemImage: "arrow.down.circle.fill")
                .font(metrics.font(11.5, weight: .semibold)).lineLimit(1)
                .foregroundStyle(positive.foregroundColor)
                .padding(.horizontal, metrics.space(10)).frame(minHeight: metrics.controlHeight(26))
                .background(positive.backgroundColor, in: Capsule())
                .overlay(Capsule().strokeBorder(positive.borderColor, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .disabled(update.isWorking)
        .help(update.detail)
    }
}

extension MainPlace {
    /// Pill and search weight: every place rests as a calm outline; Chat fills only while selected, so it
    /// matches the monochrome weight of Radar and SnapShot.
    func railSymbol(isOn: Bool) -> String {
        switch self {
        case .chat: isOn ? "bubble.left.fill" : "bubble.left"
        default: symbol
        }
    }
}
