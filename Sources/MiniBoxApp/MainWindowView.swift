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
        // These two have tools of their own in the bar, so they draw it.
        case .radar, .snapshot: content(place)
        case .chat: VStack(spacing: 0) { bar(place); content(place) }
        case .settings: VStack(spacing: 0) { bar(place); settings().frame(maxWidth: .infinity, maxHeight: .infinity) }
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
        .background(MiniBoxTheme.Obsidian.card)
        .miniBoxWindowDragHandle(zoomOnDoubleClick: true)
        .overlay(alignment: .trailing) { Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(width: 1) }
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
        return RailButton(symbol: place.symbol, name: place.name, color: place.color, help: "\(place.name): \(words) · \(place.shortcutLabel)",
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
                Text(name).font(metrics.font(11.5, weight: isOn ? .bold : .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(isOn || isHovering ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.muted)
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
            .foregroundStyle(color.opacity(isOn || isHovering ? 1 : 0.82))
            .symbolEffect(.bounce, value: bounces)
            .scaleEffect(isHovering && !reduceMotion ? 1.12 : 1)
            .frame(height: metrics.icon(25))
            .overlay(alignment: .topTrailing) {
                if count > 0 { badge.offset(x: metrics.icon(13), y: -metrics.icon(5)).transition(.scale.combined(with: .opacity)) }
            }
    }

    private var badge: some View {
        Text(count > 99 ? "99+" : "\(count)").font(metrics.font(10.5, weight: .bold)).monospacedDigit()
            .foregroundStyle(MiniBoxTheme.Obsidian.darkInk).contentTransition(.numericText())
            .padding(.horizontal, metrics.space(5)).frame(minWidth: 17 * metrics.text, minHeight: 17 * metrics.text)
            .background(countColor, in: Capsule())
            .padding(1.5).background(MiniBoxTheme.Obsidian.card, in: Capsule())
            .fixedSize()
    }

    @ViewBuilder private var background: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(11), style: .continuous)
        if isOn {
            shape.fill(color.opacity(0.17)).overlay(shape.strokeBorder(color.opacity(0.30)))
                .matchedGeometryEffect(id: "place", in: glide)
        } else if isHovering { shape.fill(.white.opacity(0.07)) }
    }

    private func bounce() { if !reduceMotion { bounces += 1 } }
}
