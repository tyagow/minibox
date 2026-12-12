import Observation
import SwiftUI

/// One thing the center can start. Each also has its own global shortcut, so the center teaches the shortcuts.
public struct MiniBoxCenterAction: Identifiable {
    public let id: String
    let title: String
    let detail: String
    /// The one letter that starts it while the center has the keyboard.
    public let key: Character
    let symbol: String
    let color: Color
    let shortcut: String
    let badge: Int
    let perform: @MainActor () -> Void

    public init(id: String, title: String, detail: String, key: Character, symbol: String, color: Color,
                shortcut: String = "", badge: Int = 0, perform: @escaping @MainActor () -> Void) {
        self.id = id
        self.title = title
        self.detail = detail
        self.key = key
        self.symbol = symbol
        self.color = color
        self.shortcut = shortcut
        self.badge = badge
        self.perform = perform
    }
}

/// Where the actions go around the dot. The column bends away from the screen edge and never leaves the screen.
struct MiniBoxCenterLayout: Equatable {
    let count: Int
    let scale: CGFloat
    let onLeft: Bool
    /// The dot, measured from the top of the panel.
    let dotY: CGFloat
    /// The panel in screen coordinates.
    let frame: CGRect

    static func dotSide(_ scale: CGFloat) -> CGFloat { 52 * scale }
    static func inset(_ scale: CGFloat) -> CGFloat { 21 * scale }

    var pitch: CGFloat { 50 * scale }
    var radius: CGFloat { 20 * scale }
    var dot: CGPoint { CGPoint(x: onLeft ? Self.inset(scale) : frame.width - Self.inset(scale), y: dotY) }

    init(count: Int, dot: CGPoint, visible: CGRect, onLeft: Bool, scale: CGFloat) {
        self.count = count
        self.scale = scale
        self.onLeft = onLeft
        let height = min(visible.height, CGFloat(count) * 50 * scale + 40 * scale)
        let width = min(visible.width, 400 * scale)
        let y = min(max(dot.y - height / 2, visible.minY), visible.maxY - height)
        let x = onLeft ? dot.x - Self.inset(scale) : dot.x + Self.inset(scale) - width
        frame = CGRect(x: x, y: y, width: width, height: height)
        dotY = y + height - dot.y
    }

    /// The resting place of an action, measured from the top of the panel.
    func bubble(_ index: Int) -> CGPoint {
        let middle = CGFloat(count - 1) / 2
        let offset = CGFloat(index) - middle
        let bend = cos(offset / max(1, middle + 0.5) * .pi / 2)
        let reach = (58 + 46 * bend) * scale
        return CGPoint(x: dot.x + (onLeft ? reach : -reach), y: frame.height / 2 + offset * pitch)
    }

    /// The whole band of an action is its target, from the dot to the far end of its name.
    func action(at point: CGPoint) -> Int? {
        let index = Int(((point.y - bubble(0).y) / pitch).rounded())
        let reach = abs(point.x - dot.x)
        guard (0..<count).contains(index), reach > 26 * scale, reach < frame.width - Self.inset(scale) else { return nil }
        return index
    }
}

/// A spring with a known position at every moment, so the drops and the icons always agree.
enum MiniBoxCenterMotion {
    static let settle = 1.1

    static func progress(_ index: Int, at time: Double, opening: Bool, nearest: Int) -> CGFloat {
        let order = Double(abs(index - nearest))
        guard opening else { return 1 - ease((time - order * 0.008) / 0.15) }
        let time = time - order * 0.03
        guard time > 0 else { return 0 }
        let omega = 2 * Double.pi / 0.40, damping = 0.66
        let damped = omega * (1 - damping * damping).squareRoot()
        let wave = cos(damped * time) + damping * omega / damped * sin(damped * time)
        return CGFloat(1 - exp(-damping * omega * time) * wave)
    }

    static func label(_ index: Int, at time: Double, opening: Bool, nearest: Int) -> CGFloat {
        opening ? ease((time - 0.13 - Double(abs(index - nearest)) * 0.03) / 0.2) : 1 - ease(time / 0.09)
    }

    private static func ease(_ value: Double) -> CGFloat {
        let value = min(1, max(0, value))
        return CGFloat(value * value * (3 - 2 * value))
    }
}

@MainActor @Observable
final class MiniBoxCenterModel {
    var actions: [MiniBoxCenterAction] = []
    var layout: MiniBoxCenterLayout?
    var isOpen = false
    var isMoving = false
    var startedAt = Date()
    var hot: Int?
    var badge = 0
    var nearest: Int {
        guard let layout else { return 0 }
        return (0..<layout.count).min { abs(layout.bubble($0).y - layout.dotY) < abs(layout.bubble($1).y - layout.dotY) } ?? 0
    }
    @ObservationIgnored var onPress: () -> Void = {}
    @ObservationIgnored var onPick: (Int) -> Void = { _ in }
}

private enum Ink {
    static let body = Color(red: 0.072, green: 0.078, blue: 0.104)
    static let lifted = Color(red: 0.15, green: 0.16, blue: 0.205)
    static let radar = Color(red: 1, green: 0.54, blue: 0.39)
    static let chat = Color(red: 0.73, green: 0.67, blue: 1)
}

// MARK: - Dot

/// Quiet until it is needed. With people or AIs waiting, its core turns warm and shows how many.
struct MiniBoxCenterDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: MiniBoxCenterModel
    let scale: CGFloat

    var body: some View {
        let waiting = model.badge > 0
        let side = (waiting ? 27 : 22) * scale
        Button(action: model.onPress) {
            ZStack {
                Circle().fill(Ink.body)
                Circle().strokeBorder(ring(waiting), lineWidth: 1.2 * scale)
                if waiting {
                    Text(model.badge > 99 ? "99" : "\(model.badge)")
                        .font(.system(size: 12.5 * scale, weight: .bold, design: .rounded)).foregroundStyle(Ink.radar)
                        .contentTransition(.numericText())
                } else {
                    Circle().fill(LinearGradient(colors: [Ink.radar, Ink.chat], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 7.5 * scale, height: 7.5 * scale)
                }
            }
            .frame(width: side, height: side)
            .scaleEffect(model.isOpen ? 1.22 : 1)
            .shadow(color: .black.opacity(0.45), radius: 5 * scale, y: 2 * scale)
            .opacity(model.isOpen || waiting ? 1 : 0.72)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.6), value: model.isOpen)
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.7), value: model.badge)
        .accessibilityLabel("Central do MiniBox")
        .accessibilityValue(waiting ? "\(model.badge) esperando você" : "")
    }

    private func ring(_ waiting: Bool) -> AnyShapeStyle {
        waiting ? AnyShapeStyle(Ink.radar.opacity(0.8)) : AnyShapeStyle(.white.opacity(model.isOpen ? 0.5 : 0.24))
    }
}

// MARK: - Bloom

/// The actions leave the dot as drops of the same liquid, then settle in a curved column.
struct MiniBoxCenterBloom: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: MiniBoxCenterModel
    /// A fixed moment, for pictures.
    var moment: Double?

    var body: some View {
        if let layout = model.layout {
            TimelineView(.animation(paused: !model.isMoving || moment != nil)) { context in
                let time = moment ?? (model.isMoving ? context.date.timeIntervalSince(model.startedAt) : 60)
                content(layout, time: reduceMotion ? 60 : time)
            }
            .frame(width: layout.frame.width, height: layout.frame.height)
            .opacity(reduceMotion && !model.isOpen ? 0 : 1)
        }
    }

    private func content(_ layout: MiniBoxCenterLayout, time: Double) -> some View {
        let nearest = model.nearest
        let drops = model.actions.indices.map { index -> CGPoint in
            let end = layout.bubble(index)
            let p = MiniBoxCenterMotion.progress(index, at: time, opening: model.isOpen, nearest: nearest)
            return CGPoint(x: layout.dot.x + (end.x - layout.dot.x) * p, y: layout.dot.y + (end.y - layout.dot.y) * p)
        }
        return ZStack {
            liquid(layout, drops)
            if let hot = model.hot, drops.indices.contains(hot), model.isOpen { thread(layout, to: drops[hot], color: model.actions[hot].color) }
            ForEach(Array(model.actions.enumerated()), id: \.element.id) { index, action in
                let shown = MiniBoxCenterMotion.progress(index, at: time, opening: model.isOpen, nearest: nearest)
                let named = MiniBoxCenterMotion.label(index, at: time, opening: model.isOpen, nearest: nearest)
                row(action, index, layout, at: drops[index], shown: shown, named: named)
            }
        }
    }

    private func liquid(_ layout: MiniBoxCenterLayout, _ drops: [CGPoint]) -> some View {
        Canvas { context, _ in
            context.addFilter(.alphaThreshold(min: 0.5, color: Ink.body))
            context.addFilter(.blur(radius: 7 * layout.scale))
            context.drawLayer { layer in
                let sizes = [CGFloat(15) * layout.scale] + drops.map { _ in layout.radius }
                for (center, radius) in zip([layout.dot] + drops, sizes) {
                    let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                    layer.fill(Path(ellipseIn: circle), with: .color(.white))
                }
            }
        }
        .shadow(color: .black.opacity(0.5), radius: 9 * layout.scale, y: 4 * layout.scale)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// A line of light from the dot to the action under the pointer.
    private func thread(_ layout: MiniBoxCenterLayout, to end: CGPoint, color: Color) -> some View {
        let start = layout.dot
        let middle = (start.x + end.x) / 2
        return Path { path in
            path.move(to: start)
            path.addCurve(to: end, control1: CGPoint(x: middle, y: start.y), control2: CGPoint(x: middle, y: end.y))
        }
        .stroke(color.opacity(0.9), style: StrokeStyle(lineWidth: 2 * layout.scale, lineCap: .round))
        .shadow(color: color.opacity(0.8), radius: 5 * layout.scale)
        .id(model.hot).transition(.opacity)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func row(_ action: MiniBoxCenterAction, _ index: Int, _ layout: MiniBoxCenterLayout, at point: CGPoint,
                     shown: CGFloat, named: CGFloat) -> some View {
        let isHot = model.hot == index
        let distance = model.hot.map { abs($0 - index) } ?? 9
        let grow: CGFloat = reduceMotion ? 1 : distance == 0 ? 1.2 : distance == 1 ? 1.05 : 1
        let side = layout.radius * 2
        let reach = layout.frame.width - abs(point.x - layout.dot.x) - MiniBoxCenterLayout.inset(layout.scale)
        let slide = (1 - named) * 16 * layout.scale * (layout.onLeft ? -1 : 1)
        let width = max(side, reach + layout.radius)
        return Button { model.onPick(index) } label: {
            HStack(spacing: 9 * layout.scale) {
                if !layout.onLeft {
                    Spacer(minLength: 0)
                    label(action, isHot, layout).offset(x: slide).opacity(named)
                }
                bubble(action, isHot, layout).frame(width: side, height: side)
                    .scaleEffect(max(0.01, min(1, shown)) * grow)
                if layout.onLeft {
                    label(action, isHot, layout).offset(x: slide).opacity(named)
                    Spacer(minLength: 0)
                }
            }
            .frame(width: width, height: layout.pitch)
            // A trace of color: the window system sends clicks on fully clear pixels to the app behind.
            .background(Color.black.opacity(0.005))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .position(x: point.x + (layout.onLeft ? 1 : -1) * (width / 2 - layout.radius), y: point.y)
        .zIndex(isHot ? 1 : 0)
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.62), value: model.hot)
        .accessibilityLabel(action.title).accessibilityHint(action.detail)
    }

    private func bubble(_ action: MiniBoxCenterAction, _ isHot: Bool, _ layout: MiniBoxCenterLayout) -> some View {
        ZStack {
            Circle().fill(isHot ? action.color : Ink.lifted)
            Circle().strokeBorder(action.color.opacity(isHot ? 1 : 0.42), lineWidth: 1.1 * layout.scale)
            Image(systemName: action.symbol).font(.system(size: 15 * layout.scale, weight: .semibold))
                .foregroundStyle(isHot ? Ink.body : action.color)
                .symbolEffect(.bounce, value: isHot)
        }
        .shadow(color: isHot ? action.color.opacity(0.55) : .clear, radius: 12 * layout.scale)
        .overlay(alignment: .topTrailing) {
            if action.badge > 0 {
                Text("\(action.badge)").font(.system(size: 10.5 * layout.scale, weight: .bold, design: .rounded))
                    .foregroundStyle(Ink.body).padding(.horizontal, 4.5 * layout.scale)
                    .frame(minWidth: 17 * layout.scale, minHeight: 17 * layout.scale)
                    .background(isHot ? Color.white : action.color, in: Capsule())
                    .offset(x: 5 * layout.scale, y: -4 * layout.scale)
            }
        }
    }

    private func label(_ action: MiniBoxCenterAction, _ isHot: Bool, _ layout: MiniBoxCenterLayout) -> some View {
        HStack(spacing: 9 * layout.scale) {
            VStack(alignment: .leading, spacing: 1 * layout.scale) {
                Text(action.title).font(.system(size: 13 * layout.scale, weight: .semibold)).foregroundStyle(.white)
                if isHot {
                    Text(action.detail).font(.system(size: 11 * layout.scale)).foregroundStyle(.white.opacity(0.76))
                }
            }
            if !action.shortcut.isEmpty {
                Text(action.shortcut).font(.system(size: 11 * layout.scale, weight: .medium, design: .rounded))
                    .foregroundStyle(isHot ? action.color : .white.opacity(0.62))
            }
        }
        .lineLimit(1).fixedSize()
        .padding(.horizontal, 11 * layout.scale).padding(.vertical, 5.5 * layout.scale)
        .background(isHot ? Ink.lifted : Ink.body.opacity(0.94), in: RoundedRectangle(cornerRadius: 12 * layout.scale, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12 * layout.scale, style: .continuous)
            .strokeBorder(isHot ? action.color.opacity(0.6) : .white.opacity(0.1)))
        .shadow(color: .black.opacity(0.35), radius: 6 * layout.scale, y: 2 * layout.scale)
    }
}
