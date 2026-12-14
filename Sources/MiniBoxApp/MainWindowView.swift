import MiniBoxCore
import SwiftUI

/// A slim rail with the places, and the place. Each place has one bar at the top.
struct MainWindowView<SettingsPage: View>: View {
    let navigation: MainNavigation
    let updater: MiniBoxUpdater
    let onSearch: () -> Void
    @ViewBuilder let settings: () -> SettingsPage

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let place = navigation.place
        return HStack(spacing: 0) {
            MainRail(navigation: navigation, update: UpdateNotice(updater.state), onSearch: onSearch,
                     onUpdate: updater.downloadAndInstallUpdate)
            ZStack {
                page(place).id(place)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: 10).combined(with: .opacity), removal: .opacity))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        }
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.86), value: place)
        .background(MiniBoxTheme.Obsidian.canvas)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    @ViewBuilder private func page(_ place: MainPlace) -> some View {
        switch place {
        // Radar, SnapShot and Settings draw their own single top bar.
        case .radar, .snapshot: content(place)
        case .chat: VStack(spacing: 0) { bar(place); content(place) }
        case .settings: settings().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func bar(_ place: MainPlace) -> some View {
        MiniBoxPlaceBar(symbol: place.symbol, name: place.name, phrase: place.phrase, color: place.color) { EmptyView() }
    }

    @ViewBuilder private func content(_ place: MainPlace) -> some View {
        if let id = place.appID, let view = navigation.registry.app(withID: id)?.makeMainView() {
            view.environment(\.miniAppAccent, place.color).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

enum MainRailPalette {
    static let voidSRGB = MiniBoxTheme.SRGB(r: 7 / 255, g: 8 / 255, b: 11 / 255)
    static let raisedSRGB = MiniBoxTheme.SRGB(r: 25 / 255, g: 29 / 255, b: 38 / 255)
    static let darkInkSRGB = MiniBoxTheme.SRGB(r: 7 / 255, g: 16 / 255, b: 19 / 255)
    static let badgeCoralSRGB = MiniBoxTheme.SRGB(r: 1.0, g: 0.54, b: 0.39)
    static let badgeAmberSRGB = MiniBoxTheme.SRGB(r: 0.95, g: 0.64, b: 0.14)

    static let void = voidSRGB.color
    static let raised = raisedSRGB.color
    static let hairline = Color.white.opacity(0.07)
    static let hover = Color.white.opacity(0.05)
    static let specularTop = Color.white.opacity(0.09)
    static let specularBottom = Color.white.opacity(0.03)
}

struct MainRail: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let navigation: MainNavigation
    let update: UpdateNotice?
    let onSearch: () -> Void
    let onUpdate: () -> Void
    @Namespace private var glide

    static func width(_ metrics: MiniBoxScaleMetrics) -> CGFloat {
        min(112, max(76, 84 + (metrics.text - 1) * 50 + (metrics.density.factor - 1) * 20))
    }

    var body: some View {
        // The smallest window with the largest text has room only for the short rail.
        ViewThatFits(in: .vertical) {
            column(isShort: false)
            column(isShort: true)
        }
        .padding(.horizontal, metrics.space(7)).padding(.bottom, metrics.space(8))
        .frame(width: Self.width(metrics)).frame(maxHeight: .infinity)
        .background(MainRailPalette.void)
        .miniBoxWindowDragHandle(zoomOnDoubleClick: true)
        .overlay(alignment: .trailing) { Rectangle().fill(MainRailPalette.hairline).frame(width: 1) }
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78), value: navigation.place)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.70), value: update)
    }

    private func column(isShort: Bool) -> some View {
        VStack(spacing: metrics.space(isShort ? 1 : 5)) {
            // The close, minimize and zoom buttons of the window are here.
            Color.clear.frame(height: max(38, metrics.controlHeight(isShort ? 38 : MiniBoxPlaceBar<EmptyView>.height)))
            ForEach(navigation.tools) { place(for: $0, isShort: isShort) }
            Spacer(minLength: metrics.space(6))
            if let update {
                RailButton(symbol: "arrow.down.circle.fill", name: update.title, color: MiniBoxTheme.actionToken(for: .positive).foregroundColor,
                           help: update.detail, isShort: isShort, glide: glide, action: onUpdate).disabled(update.isWorking)
            }
            RailButton(symbol: "magnifyingglass", name: "Buscar", help: "Buscar em tudo · ⌘K", isShort: isShort, glide: glide, action: onSearch)
            place(for: .settings, isShort: isShort)
        }
    }

    private func place(for place: MainPlace, isShort: Bool) -> some View {
        let count = navigation.count(place)
        let words = count == 0 ? place.phrase : place == .radar ? "\(count) esperam você" : "\(count) para resolver"
        return RailButton(symbol: place.railSymbol(isOn: navigation.place == place), name: place.name, color: place.color, help: "\(place.name): \(words) · \(place.shortcutLabel)",
                          count: count, countColor: place == .settings ? MiniBoxTheme.signalAmber : place.color,
                          isOn: navigation.place == place, isShort: isShort, glide: glide) { navigation.open(place) }
    }
}

private struct RailButton: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let symbol: String
    let name: String
    var color = MiniBoxTheme.Obsidian.ink
    var help = ""
    var count = 0
    var countColor = Color.clear
    var isOn = false
    var isShort = false
    let glide: Namespace.ID
    let action: () -> Void
    @State private var isHovering = false
    @State private var bounces = 0

    var body: some View {
        Button(action: action) {
            VStack(spacing: metrics.space(isShort ? 2 : 5)) {
                icon
                Text(name).font(metrics.font(12, weight: isOn ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(isOn ? MiniBoxTheme.Obsidian.ink : isHovering ? MiniBoxTheme.Obsidian.muted : MiniBoxTheme.Obsidian.faint)
            }
            .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(isShort ? 46 : 58))
            .background { background }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(count == 0 ? name : "\(name), \(count)").accessibilityAddTraits(isOn ? .isSelected : [])
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.66), value: isHovering)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.58), value: count)
        .onHover { inside in
            isHovering = inside
            if inside { bounce() }
        }
        .onChange(of: count) { old, new in if new > old { bounce() } }
    }

    private var icon: some View {
        Image(systemName: symbol).font(.system(size: metrics.icon(20), weight: .semibold))
            .foregroundStyle(isOn ? color : isHovering ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.muted)
            .symbolEffect(.bounce, value: bounces)
            .scaleEffect(isHovering && !reduceMotion ? 1.06 : 1)
            .frame(height: metrics.icon(25))
            .overlay(alignment: .topTrailing) {
                if count > 0 { badge.offset(x: metrics.icon(13), y: -metrics.icon(5)).transition(.scale.combined(with: .opacity)) }
            }
    }

    private var badge: some View {
        let side = 16 * metrics.text
        return Text(count > 99 ? "99+" : "\(count)").font(metrics.font(11, weight: .semibold)).monospacedDigit()
            .foregroundStyle(MiniBoxTheme.Obsidian.darkInk).contentTransition(.numericText())
            .padding(.horizontal, count > 9 ? metrics.space(4.5) : 0).frame(minWidth: side, minHeight: side)
            .background(countColor, in: Capsule())
            .padding(1.5).background(isOn ? MainRailPalette.raised : MainRailPalette.void, in: Capsule())
            .fixedSize()
    }

    @ViewBuilder private var background: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(12), style: .continuous)
        if isOn {
            shape.fill(MainRailPalette.raised)
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [MainRailPalette.specularTop, MainRailPalette.specularBottom],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                )
                .matchedGeometryEffect(id: "place", in: glide)
        } else if isHovering {
            shape.fill(MainRailPalette.hover)
        }
    }

    private func bounce() { if !reduceMotion { bounces += 1 } }
}

extension MainPlace {
    /// Rail weight: every place rests as a calm outline; Chat fills only while selected, so it
    /// matches the monochrome weight of Radar and SnapShot.
    func railSymbol(isOn: Bool) -> String {
        switch self {
        case .chat: isOn ? "bubble.left.fill" : "bubble.left"
        default: symbol
        }
    }
}
