import AppKit
import MiniBoxCore
import PrismTool
import SnapShotTool
import SwiftUI

/// One calm glass strip on top with the places as pills, and the place under it: no side rail.
struct MainWindowView<SettingsPage: View>: View {
    let navigation: MainNavigation
    let updater: MiniBoxUpdater
    let onSearch: () -> Void
    /// The view of a place. Radar, Chat and SnapShot are the main view of their app; Estúdio and Replay are a second view of one.
    var placeView: @MainActor (MainPlace, MiniApp) -> AnyView? = MainPlaceViews.standard
    @ViewBuilder let settings: () -> SettingsPage

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(navigation: MainNavigation, updater: MiniBoxUpdater, onSearch: @escaping () -> Void,
         placeView: @escaping @MainActor (MainPlace, MiniApp) -> AnyView? = MainPlaceViews.standard,
         @ViewBuilder settings: @escaping () -> SettingsPage) {
        self.navigation = navigation
        self.updater = updater
        self.onSearch = onSearch
        self.placeView = placeView
        self.settings = settings
    }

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
            // Every page inside paints nothing: one sheet of frosted glass from the bar to the bottom edge.
            .environment(\.miniboxIsGlassShell, true)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.86), value: place)
        .background { MainGlassBackdrop() }
        .overlay { MainGlassEdge().allowsHitTesting(false) }
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    @ViewBuilder private func page(_ place: MainPlace) -> some View {
        switch place {
        // The glass bar names the place, so the pages start with their own content.
        case .radar, .chat, .studio, .snapshot, .replay: content(place)
        case .settings: settings().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func content(_ place: MainPlace) -> some View {
        if let id = place.appID, let app = navigation.registry.app(withID: id), let view = placeView(place, app) {
            view.environment(\.miniAppAccent, place.color).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// How the real apps fill each place of the main window.
@MainActor
enum MainPlaceViews {
    static func standard(_ place: MainPlace, _ app: MiniApp) -> AnyView? {
        switch place {
        case .studio:
            return (app as? PrismMiniApp)?.makeStudioView()
        case .replay:
            return (app as? SnapShotMiniApp)?.makeReplayView()
        case .radar, .chat, .snapshot, .settings:
            return app.makeMainView()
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
    /// Smoke over the native blur: low enough that the desktop glows through (Mock A), high enough for R18.
    static let veilOpacity = MiniBoxTheme.GlassShell.tintOpacity
    static let pillFill = Color.white.opacity(0.13)
    static let hover = Color.white.opacity(0.06)
    static let hairline = MiniBoxTheme.GlassShell.hairline
    /// The places capsule: a little lighter glass than the window, lit on its top edge.
    static let groupFillOpacity = 0.07
    static let groupFill = Color.white.opacity(groupFillOpacity)

    /// The rim of the places capsule: light on top, nearly gone at the bottom.
    static var groupRim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)
    }

    /// The light on the top edge of glass, brightest in the middle.
    static var specularRim: LinearGradient { MiniBoxTheme.GlassShell.specularRim }

    /// The rim of a pill: light on top, gone at the bottom.
    static var pillRim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom)
    }

    /// Height of the glass bar: 44 pt at 100%, a little taller for large text.
    static func barHeight(_ metrics: MiniBoxScaleMetrics) -> CGFloat {
        min(56, max(44, 44 + (metrics.text - 1) * 24))
    }
}

/// Real frosted dark glass under the whole window: the native HUD blur, a smoked tint and a faint sheen on top,
/// so the desktop glows through while the text stays sharp.
struct MainGlassBackdrop: View {
    @Environment(\.mainGlassNativeBlur) private var nativeBlur

    var body: some View {
        ZStack {
            // An offscreen preview cannot sample the desktop, so it draws its own blurred desktop under the tint instead.
            if nativeBlur { GlassVibrancy(material: .hudWindow) }
            MiniBoxTheme.GlassShell.tint
            MiniBoxTheme.GlassShell.sheen
        }
        .ignoresSafeArea()
    }
}

/// The 1 px specular light on the top edge and the 0.75 pt white outline of the glass window.
struct MainGlassEdge: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ZStack(alignment: .top) {
            Rectangle().strokeBorder(MiniBoxTheme.GlassShell.outerBorder, lineWidth: 0.75)
            MiniBoxTheme.GlassShell.specularRim.frame(height: 1 / max(displayScale, 1))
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
        // No band and no line under it: the bar is the same sheet of glass as the page below (Mock A).
        .background(TrafficLightAnchor(height: MainGlassPalette.barHeight(metrics)))
        .miniBoxWindowDragHandle(zoomOnDoubleClick: true)
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80), value: navigation.place)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.72), value: update)
    }

    private var settingsHelp: String {
        let problems = navigation.count(.settings)
        return problems == 0 ? "Ajustes · ⌘," : "Ajustes: \(problems) para resolver · ⌘,"
    }

    /// One glass capsule with a pill for each place that has an app; the active pill slides between them.
    private var pills: some View {
        HStack(spacing: 2) {
            ForEach(navigation.tools) { place in
                GlassPlacePill(place: place, count: navigation.count(place), isOn: navigation.place == place, glide: glide) {
                    navigation.open(place)
                }
            }
        }
        .padding(2)
        .background(MainGlassPalette.groupFill, in: Capsule())
        .overlay(Capsule().strokeBorder(MainGlassPalette.groupRim, lineWidth: 0.75))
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
                    .font(metrics.font(12, weight: isOn ? .semibold : .regular)).lineLimit(1)
                    .foregroundStyle(isOn ? MiniBoxTheme.Obsidian.ink : isHovering ? MiniBoxTheme.Obsidian.muted : MainGlassPalette.quiet)
                if count > 0 { badge.transition(.scale.combined(with: .opacity)) }
            }
            .padding(.horizontal, metrics.space(11))
            .frame(minHeight: metrics.controlHeight(26))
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
                .shadow(color: .black.opacity(0.22), radius: 4, y: 1)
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

private struct MainGlassNativeBlurKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// False only in offscreen previews, which draw an invented desktop where the native blur would sample the real one.
    var mainGlassNativeBlur: Bool {
        get { self[MainGlassNativeBlurKey.self] }
        set { self[MainGlassNativeBlurKey.self] = newValue }
    }
}
