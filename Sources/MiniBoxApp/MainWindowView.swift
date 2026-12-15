import AppKit
import DiskSweepTool
import MiniBoxCore
import PrismTool
import SnapShotTool
import SwiftUI

/// One calm glass strip on top with the places as pills, and the place under it: no side rail.
struct MainWindowView<SettingsPage: View>: View {
    let navigation: MainNavigation
    let updater: MiniBoxUpdater
    let onSearch: () -> Void
    let onDiskHealth: (() -> Void)?
    /// The view of a place. Radar, Chat and SnapShot are the main view of their app; Estúdio and Replay are a second view of one.
    var placeView: @MainActor (MainPlace, MiniApp) -> AnyView? = MainPlaceViews.standard
    @ViewBuilder let settings: () -> SettingsPage

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The tools the place on screen puts in the glass bar (the Radar's Teatro), through `miniBoxPlaceTool(_:)`.
    @State private var placeTools: [MiniBoxPlaceTool] = []

    init(navigation: MainNavigation, updater: MiniBoxUpdater, onSearch: @escaping () -> Void,
         onDiskHealth: (() -> Void)? = nil,
         placeView: @escaping @MainActor (MainPlace, MiniApp) -> AnyView? = MainPlaceViews.standard,
         @ViewBuilder settings: @escaping () -> SettingsPage) {
        self.navigation = navigation
        self.updater = updater
        self.onSearch = onSearch
        self.onDiskHealth = onDiskHealth
        self.placeView = placeView
        self.settings = settings
    }

    var body: some View {
        let place = navigation.place
        return VStack(spacing: 0) {
            MainGlassBar(navigation: navigation, update: UpdateNotice(updater.state), onSearch: onSearch,
                         onDiskHealth: onDiskHealth, onUpdate: updater.downloadAndInstallUpdate, placeTools: placeTools)
            ZStack {
                page(place).id(place)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: 8).combined(with: .opacity), removal: .opacity))
            }
            .onPreferenceChange(MiniBoxPlaceToolsKey.self) { tools in
                MainActor.assumeIsolated { placeTools = tools }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            // Every page inside paints nothing: one sheet of frosted glass from the bar to the bottom edge.
            .environment(\.miniboxIsGlassShell, true)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.86), value: place)
        .background {
            // The Estúdio paints its dusk sky behind the bar too, so the window is one surface.
            // Replay wears the same glass as every other place: its header is never a black strip.
            if place == .studio { ImageStudioBackdrop() }
            else { MainGlassBackdrop(reading: MainGlassBackdrop.readsOnPane(place)) }
        }
        .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.GlassShell.windowRadius, style: .continuous))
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

/// The colors of the glass shell. Darkroom is the near-black of a pressed bar button; the badges keep dark ink.
enum MainGlassPalette {
    static let darkroomSRGB = MiniBoxTheme.SRGB(r: 5 / 255, g: 5 / 255, b: 7 / 255)
    static let darkInkSRGB = MiniBoxTheme.Obsidian.RGB.darkInk
    static let badgeCoralSRGB = MiniBoxTheme.PlaceAccent.radar
    static let badgeAmberSRGB = MiniBoxTheme.signalAmberSRGB
    /// The inactive places on the shaded capsule.
    static let quietSRGB = MiniBoxTheme.SRGB(r: 0.84, g: 0.88, b: 0.94)

    static let darkroom = darkroomSRGB.color
    static let quiet = quietSRGB.color
    /// The whole-window tint. Reading surfaces supply their own contrast.
    static let veilOpacity = MiniBoxTheme.GlassShell.tintOpacity
    static let pillFill = Color.white.opacity(0.13)
    static let hover = Color.white.opacity(0.06)
    static let hairline = MiniBoxTheme.GlassShell.hairline
    /// Shade only the capsule so the place names stay legible against white.
    static let groupFillOpacity = 0.78
    static let groupFill = MiniBoxTheme.GlassShell.cardSRGB.color.opacity(groupFillOpacity)

    /// The rim of the places capsule: light on top, nearly gone at the bottom.
    static var groupRim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)
    }

    /// The rim catches more light along the top.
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

/// The desktop is sampled by AppKit. Only a cool tint and a highlight cover the full window.
/// The app-wide transparency (`MiniBoxAppearance`) lays the opaque Radar stage under them: at Vidro only as much as the
/// wallpaper under the window needs for 4.5:1 (none over a dark one), a veil at Fosco, all of it at Sólido and with
/// Reduce Transparency.
struct MainGlassBackdrop: View {
    @Environment(\.mainGlassNativeBlur) private var nativeBlur
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.miniboxAppearanceLevel) private var forcedLevel
    @Environment(\.miniboxAppearanceStore) private var store
    /// The Radar sets its text straight on the glass: headings, hints, section names, empty states. Over a light desktop
    /// it reads on the detached window's navy pane, so that text keeps 4.5:1 (R18); over a dark one the pane fades out
    /// and the Radar is clear glass, as before bd36c5c (`MiniBoxAdaptiveGlass`, surface `.mainReading`).
    var reading = false

    /// The places whose text sits straight on the glass and so read on the pane as the desktop gets lighter.
    static func readsOnPane(_ place: MainPlace) -> Bool { place == .radar }

    /// The glass this backdrop draws: the Radar's pane, or the clear tint of Chat and Replay.
    var surface: MiniBoxGlassSurface { reading ? .mainReading : .mainClear }

    var body: some View {
        let level = reduceTransparency ? 1 : forcedLevel ?? (store ?? .shared).effectiveLevel
        let surface = surface
        // Vidro follows the wallpaper under the window (§6.5): over a dark one the Radar is clear glass again,
        // over a light one the veil and the pane come back only as far as the faintest text needs for 4.5:1.
        MiniBoxAdaptiveVeilLayer(level: level, surface: surface, sampling: nativeBlur) { glass in
            ZStack {
                // An offscreen preview cannot sample the desktop, so it draws its own blurred desktop under the tint instead.
                if nativeBlur && MiniBoxAppearanceMath.usesBlur(level) { GlassVibrancy() }
                MiniBoxTheaterGlass.stage.opacity(glass.veil)
                ZStack {
                    MiniBoxTheme.GlassShell.tint
                    MiniBoxTheme.GlassShell.sheen
                }
                .opacity(glass.clearLayerOpacity(surface))
                if surface == .mainReading { MiniBoxTheme.VetoGlass.pane(opacities: glass.paneOpacities(surface)) }
            }
        }
        .ignoresSafeArea()
    }
}

/// A single physical pixel follows the continuous corners, including at Retina scale.
struct MainGlassEdge: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        RoundedRectangle(cornerRadius: MiniBoxTheme.GlassShell.windowRadius, style: .continuous)
            .strokeBorder(MainGlassPalette.specularRim, lineWidth: 1 / max(displayScale, 1))
            .ignoresSafeArea()
    }
}

struct GlassVibrancy: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        // A dark HUD material obscures the wallpaper even with a clear SwiftUI overlay.
        view.material = .titlebar
        view.appearance = NSAppearance(named: .aqua)
        view.alphaValue = 0.14
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// The 44 pt glass strip: the window buttons, the places as pills, then search, update and settings.
struct MainGlassBar: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let navigation: MainNavigation
    let update: UpdateNotice?
    let onSearch: () -> Void
    let onDiskHealth: (() -> Void)?
    let onUpdate: () -> Void
    /// The place's own tools, first in the right group (the Radar's Teatro).
    var placeTools: [MiniBoxPlaceTool] = []
    @Namespace private var glide

    /// Room for the close, minimize and zoom buttons of the window.
    static let trafficLightsWidth: CGFloat = 78

    var body: some View {
        HStack(spacing: metrics.space(10)) {
            Color.clear.frame(width: Self.trafficLightsWidth, height: 1)
            pills
            Spacer(minLength: metrics.space(12))
            HStack(spacing: metrics.space(4)) {
                ForEach(placeTools) { tool in
                    GlassGhostButton(symbol: tool.symbol, name: tool.name, shortcut: tool.shortcut) { tool.action() }
                        .background(MainGlassPalette.groupFill, in: Circle())
                        .disabled(!tool.isEnabled).opacity(tool.isEnabled ? 1 : 0.45)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
                if let update {
                    GlassUpdatePill(update: update, action: onUpdate)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
                if let onDiskHealth {
                    diskHealthButton(action: onDiskHealth)
                }
                styleSwitch
                GlassGhostButton(symbol: "magnifyingglass", name: "Buscar em tudo", shortcut: "⌘K", action: onSearch)
                    .background(MainGlassPalette.groupFill, in: Circle())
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

    /// Direct top-bar trigger for Saúde do Mac (Disk + M4 System Pulse), lighting up when disk/swap/simulators need attention.
    private func diskHealthButton(action: @escaping () -> Void) -> some View {
        let badge = DiskSweepStore.shared.topBarBadge
        let dotColor: Color? = switch badge.health {
        case .healthy: nil
        case .attention: MainGlassPalette.badgeAmberSRGB.color
        case .critical: MainGlassPalette.badgeCoralSRGB.color
        }
        return GlassGhostButton(
            symbol: "internaldrive",
            name: badge.tooltip,
            shortcut: "",
            dot: dotColor,
            action: action
        )
        .background(MainGlassPalette.groupFill, in: Circle())
        .accessibilityLabel(badge.tooltip)
    }

    /// The quick switch of the app-wide transparency: one click goes Vidro → Fosco → Sólido, in every window at once.
    private var styleSwitch: some View {
        let appearance = MiniBoxAppearance.shared, now = appearance.preset, next = now.next
        return GlassGhostButton(symbol: now.symbol, name: "Estilo \(now.title). Clique para \(next.title)", shortcut: "") {
            withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) { appearance.cycle() }
        }
        .background(MainGlassPalette.groupFill, in: Circle())
        .disabled(appearance.systemReducesTransparency)
        .accessibilityLabel("Estilo: \(now.title)")
    }

    /// Secondary destinations share their parent pill, including when reached by shortcut.
    private var primaryPlaces: [MainPlace] {
        let tools = navigation.tools
        return [MainPlace.radar, .chat, .studio, .replay].compactMap { place in
            tools.contains(place) ? place : companion(for: place)
        }
    }

    private func companion(for place: MainPlace) -> MainPlace? {
        switch place {
        case .studio: navigation.tools.contains(.snapshot) ? .snapshot : nil
        case .replay: .settings
        default: nil
        }
    }

    private var pills: some View {
        HStack(spacing: 2) {
            ForEach(primaryPlaces) { place in
                let companion = companion(for: place)
                let active = navigation.place == place || navigation.place == companion
                HStack(spacing: 0) {
                    GlassPlacePill(place: place, count: navigation.count(place), isOn: navigation.place == place) {
                        navigation.open(place)
                    }
                    if let companion {
                        GlassGhostButton(symbol: companion.railSymbol(isOn: navigation.place == companion),
                                         name: companion.name, shortcut: companion.shortcutLabel,
                                         dot: navigation.count(companion) > 0 ? MainGlassPalette.badgeAmberSRGB.color : nil,
                                         isOn: navigation.place == companion) { navigation.open(companion) }
                    }
                }
                .padding(.trailing, companion == nil ? 0 : 3)
                .background {
                    if active {
                        Capsule().fill(MainGlassPalette.pillFill)
                            .overlay(Capsule().strokeBorder(MainGlassPalette.pillRim, lineWidth: 0.75))
                            .matchedGeometryEffect(id: "place", in: glide)
                    }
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
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: metrics.space(6)) {
                Text(place.name)
                    .font(metrics.font(MiniBoxTheme.GlassShell.place, weight: isOn ? .medium : .regular)).lineLimit(1)
                    .foregroundStyle(isOn ? MiniBoxTheme.Obsidian.ink : isHovering ? .white : MainGlassPalette.quiet)
                if count > 0 { badge.transition(.scale.combined(with: .opacity)) }
            }
            .padding(.horizontal, metrics.space(9))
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
        if isHovering {
            Capsule().fill(MainGlassPalette.hover)
        }
    }
}

/// A quiet icon with no box. It lights on hover; a dot says that something needs a look.
private struct GlassGhostButton: View {
    @Environment(\.miniboxScale) private var metrics
    let symbol: String
    let name: String
    let shortcut: String
    var dot: Color?
    var isOn = false
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: metrics.icon(15), weight: .medium))
                .foregroundStyle(isOn || isHovering ? MiniBoxTheme.Obsidian.ink : MainGlassPalette.quiet)
                .shadow(color: .black.opacity(0.7), radius: 1, y: 1)
                .frame(width: metrics.controlHeight(30), height: metrics.controlHeight(30))
                .background(Circle().fill(isOn ? MainGlassPalette.darkroom : isHovering ? MainGlassPalette.hover : .clear))
                .overlay(alignment: .topTrailing) {
                    if let dot {
                        Circle().fill(dot).frame(width: 7, height: 7)
                            .overlay(Circle().strokeBorder(MainGlassPalette.darkroom, lineWidth: 1.5)).offset(x: -4, y: 5)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: name, shortcut: shortcut, side: .bottom)
        .accessibilityValue(dot == nil ? "" : "Precisa de atenção")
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
