import Observation
import SwiftUI

/// One thing the center can start. Each also has its own global shortcut, so the center teaches the shortcuts.
public struct MiniBoxCenterAction: Identifiable, Sendable {
    public let id: String
    let title: String
    let detail: String
    /// The one letter that starts it while the center has the keyboard.
    public let key: Character
    let symbol: String
    let color: Color
    let shortcut: String
    let badge: Int
    /// A place that is kept for an idea the private AI still writes.
    var isWaiting = false
    let perform: @MainActor @Sendable () -> Void

    static func waiting(_ index: Int) -> Self {
        var place = Self(id: "idea.\(index + 1)", title: "", detail: "", key: "\0", symbol: "sparkle", color: .mint) {}
        place.isWaiting = true
        return place
    }

    public init(id: String, title: String, detail: String, key: Character, symbol: String, color: Color,
                shortcut: String = "", badge: Int = 0, perform: @escaping @MainActor @Sendable () -> Void) {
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

/// Where the actions rest, for one place of the dot. All points are screen points, with y going up.
/// The form follows the free space: a ring in the open, a row at the top or bottom, a curved column at a side, a fan in a corner.
struct MiniBoxCenterLayout: Equatable {
    enum Form { case ring, row, column, fan }
    enum NameSide { case left, right, above, below }
    struct Slot: Equatable {
        let point: CGPoint
        let name: NameSide
    }

    let form: Form
    let dot: CGPoint
    let area: CGRect
    let scale: CGFloat
    /// The Center is drawn at Tiago's reading scale (`scale`), so its words use the same scale through the type API.
    var metrics: MiniBoxScaleMetrics { MiniBoxScaleMetrics(text: Double(scale)) }
    let slots: [Slot]

    static func dotSide(_ scale: CGFloat) -> CGFloat { 52 * scale }
    static func inset(_ scale: CGFloat) -> CGFloat { dotSide(scale) / 2 }
    static let nameLength: CGFloat = 240
    private static let restingName: CGFloat = 190

    var radius: CGFloat { 20 * scale }

    /// `lead` actions come first. A ring keeps them together at its top.
    init(count: Int, lead: Int = 1, dot: CGPoint, area: CGRect, scale: CGFloat) {
        self.dot = dot
        self.area = area
        self.scale = scale
        let pitch = 46 * scale, middle = CGFloat(count - 1) / 2, edge = 24 * scale
        // Toward the larger free side.
        let inX: CGFloat = dot.x < area.midX ? 1 : -1, inY: CGFloat = dot.y < area.midY ? 1 : -1
        let ring = max(62, CGFloat(count) * 7.6) * scale
        let roomX = min(dot.x - area.minX, area.maxX - dot.x), roomY = min(dot.y - area.minY, area.maxY - dot.y)
        let isOpenX = roomX >= ring + (28 + Self.restingName) * scale, isOpenY = roomY >= ring + 74 * scale
        let halfColumn = middle * pitch + edge
        /// Moves a line of actions back inside the screen.
        func shift(_ from: CGFloat, _ to: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            from < low ? low - from : to > high ? high - to : 0
        }
        func bend(_ offset: CGFloat) -> CGFloat { cos(offset / max(1, middle + 0.5) * .pi / 2) }

        if isOpenX, isOpenY {
            form = .ring
            slots = (0..<count).map { index in
                let angle = CGFloat.pi / 2 - (CGFloat(index) - CGFloat(max(1, lead) - 1) / 2) / CGFloat(count) * 2 * .pi
                let x = cos(angle), y = sin(angle)
                let name: NameSide = abs(x) < 0.3 ? (y > 0 ? .above : .below) : x > 0 ? .right : .left
                return Slot(point: CGPoint(x: dot.x + x * ring, y: dot.y + y * ring), name: name)
            }
        } else if isOpenX {
            form = .row
            let step = 62 * scale, half = middle * step + step / 2
            let move = shift(dot.x - half, dot.x + half, area.minX, area.maxX)
            slots = (0..<count).map { index in
                let offset = CGFloat(index) - middle
                return Slot(point: CGPoint(x: dot.x + offset * step + move, y: dot.y + inY * (44 + 16 * bend(offset)) * scale),
                            name: inY > 0 ? .above : .below)
            }
        } else if roomY >= halfColumn * 0.6 {
            form = .column
            let move = shift(dot.y - halfColumn, dot.y + halfColumn, area.minY, area.maxY)
            slots = (0..<count).map { index in
                let offset = CGFloat(index) - middle
                return Slot(point: CGPoint(x: dot.x + inX * (46 + 24 * bend(offset)) * scale, y: dot.y - offset * pitch + move),
                            name: inX > 0 ? .right : .left)
            }
        } else {
            form = .fan
            slots = (0..<count).map { index in
                let turn = CGFloat(index) / CGFloat(max(1, count - 1)) * .pi / 2
                return Slot(point: CGPoint(x: dot.x + inX * (44 + 42 * cos(turn)) * scale, y: dot.y + inY * CGFloat(index) * pitch),
                            name: inX > 0 ? .right : .left)
            }
        }
    }

    /// How far the pointer is from an action: the path from the dot, the icon, and its name all count.
    func distance(_ index: Int, to point: CGPoint) -> CGFloat {
        let slot = slots[index], length = Self.nameLength * 0.8 * scale
        let end: CGPoint = switch slot.name {
        case .left: CGPoint(x: slot.point.x - length, y: slot.point.y)
        case .right: CGPoint(x: slot.point.x + length, y: slot.point.y)
        case .above: CGPoint(x: slot.point.x, y: slot.point.y + 50 * scale)
        case .below: CGPoint(x: slot.point.x, y: slot.point.y - 50 * scale)
        }
        return min(Self.gap(point, dot, slot.point), Self.gap(point, slot.point, end))
    }

    func action(at point: CGPoint, now: Int? = nil) -> Int? {
        guard hypot(point.x - dot.x, point.y - dot.y) > 24 * scale else { return nil }
        let gaps = slots.indices.map { distance($0, to: point) }
        guard let best = gaps.indices.min(by: { gaps[$0] < gaps[$1] }), gaps[best] < 34 * scale else { return nil }
        // Between two actions the current one stays, so a trembling hand does not flicker.
        if let now, gaps.indices.contains(now), gaps[now] < gaps[best] + 5 * scale { return now }
        return best
    }

    func isNear(_ point: CGPoint) -> Bool {
        hypot(point.x - dot.x, point.y - dot.y) < 70 * scale || slots.indices.contains { distance($0, to: point) < 62 * scale }
    }

    private static func gap(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let x = b.x - a.x, y = b.y - a.y, length = x * x + y * y
        let t = length == 0 ? 0 : min(1, max(0, ((p.x - a.x) * x + (p.y - a.y) * y) / length))
        return hypot(p.x - a.x - t * x, p.y - a.y - t * y)
    }
}

/// Every icon is a small weight on a spring. A new form, a moved dot or a moved pointer only changes where it is pulled,
/// so nothing ever jumps: the movement continues from where each icon is, at the speed it has.
struct MiniBoxCenterMotion {
    struct Drop: Equatable {
        var point: CGPoint
        var velocity = CGVector.zero
        /// 0 inside the dot, 1 at rest, more under the pointer.
        var size: CGFloat = 0
        var sizeVelocity: CGFloat = 0
        var name: CGFloat = 0
    }

    private(set) var drops: [Drop] = []
    private var age = 0.0

    mutating func start(_ count: Int, at dot: CGPoint) {
        drops = Array(repeating: Drop(point: dot), count: count)
        age = 0
    }

    /// Moves everything by `time`. Returns false when all is at rest.
    mutating func step(_ time: Double, _ layout: MiniBoxCenterLayout, hot: Int?, pointer: CGPoint?, isOpen: Bool, showsNames: Bool,
                       gone: Set<Int> = [], waiting: Set<Int> = [], isCalm: Bool = false) -> Bool {
        let time = min(time, 1.0 / 20), parts = 4
        age += time
        var moves = false
        for index in drops.indices where layout.slots.indices.contains(index) {
            let waits = isOpen && age < Double(index) * 0.013
            let lives = isOpen && !waits && !gone.contains(index)
            let goal = lives ? rest(index, layout, hot: isCalm ? nil : hot, pointer: pointer) : layout.dot
            let size = !lives ? 0 : waiting.contains(index) ? 0.58 : 1 + (isCalm ? 0 : lift(index, layout, hot: hot, pointer: pointer))
            var drop = drops[index]
            if isCalm {
                drop = Drop(point: goal, size: size, name: drop.name)
            } else {
                let speed = CGFloat(2 * Double.pi / (isOpen ? 0.30 : 0.19)), damping: CGFloat = isOpen ? 0.66 : 0.96
                let dt = CGFloat(time) / CGFloat(parts)
                for _ in 0..<parts {
                    drop.velocity.dx += (speed * speed * (goal.x - drop.point.x) - 2 * damping * speed * drop.velocity.dx) * dt
                    drop.velocity.dy += (speed * speed * (goal.y - drop.point.y) - 2 * damping * speed * drop.velocity.dy) * dt
                    drop.sizeVelocity += (speed * speed * (size - drop.size) - 2 * damping * speed * drop.sizeVelocity) * dt
                    drop.point.x += drop.velocity.dx * dt
                    drop.point.y += drop.velocity.dy * dt
                    drop.size += drop.sizeVelocity * dt
                }
            }
            let named = lives && showsNames && !waiting.contains(index) && drop.size > 0.65
            drop.name = min(1, max(0, drop.name + CGFloat(time / (named ? 0.15 : -0.08))))
            let isAtRest = hypot(goal.x - drop.point.x, goal.y - drop.point.y) < 0.08 && hypot(drop.velocity.dx, drop.velocity.dy) < 1
                && abs(size - drop.size) < 0.002 && drop.name == (named ? 1 : 0)
            if isAtRest { drop = Drop(point: goal, size: size, name: drop.name) }
            if !isAtRest || waits { moves = true }
            drops[index] = drop
        }
        return moves
    }

    /// The icon under the pointer leans to it. Its neighbours make room.
    private func rest(_ index: Int, _ layout: MiniBoxCenterLayout, hot: Int?, pointer: CGPoint?) -> CGPoint {
        let home = layout.slots[index].point
        guard let hot, layout.slots.indices.contains(hot) else { return home }
        let center = layout.slots[hot].point, s = layout.scale
        if index == hot {
            guard let pointer else { return home }
            let x = pointer.x - home.x, y = pointer.y - home.y, far = max(1, hypot(x, y) / (40 * s))
            return CGPoint(x: home.x + x / far * 0.26, y: home.y + y / far * 0.26)
        }
        let x = home.x - center.x, y = home.y - center.y, length = max(1, hypot(x, y))
        let near = pointer == nil ? 1 : max(0, 1 - layout.distance(hot, to: pointer ?? center) / (40 * s))
        let push = 12 * s * exp(-(length - 46 * s) / (56 * s)) * near
        return CGPoint(x: home.x + x / length * push, y: home.y + y / length * push)
    }

    private func lift(_ index: Int, _ layout: MiniBoxCenterLayout, hot: Int?, pointer: CGPoint?) -> CGFloat {
        guard hot != nil else { return 0 }
        guard let pointer else { return index == hot ? 0.30 : 0 }
        let gap = layout.distance(index, to: pointer) / (30 * layout.scale)
        return 0.30 * exp(-gap * gap / 2)
    }
}

@MainActor @Observable
final class MiniBoxCenterModel {
    var actions: [MiniBoxCenterAction] = []
    var layout: MiniBoxCenterLayout?
    var drops: [MiniBoxCenterMotion.Drop] = []
    var isOpen = false
    var hot: Int?

    var warning: String?
    var badge = 0 {
        didSet { if badge > oldValue { show(.attention) } }
    }
    enum Flash { case attention, success }
    private(set) var flash: Flash?
    @ObservationIgnored private var fade: Task<Void, Never>?
    private var jobs: Set<UUID> = []
    var working: Bool { !jobs.isEmpty }

    func signal(_ event: MiniBoxCenterController.Signal) {
        switch event {
        case .started(let id): jobs.insert(id)
        case .cancelled(let id): jobs.remove(id)
        case .finished(let id):
            if jobs.remove(id) != nil { show(.success) }
        }
    }

    private func show(_ effect: Flash) {
        fade?.cancel()
        flash = effect
        fade = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(effect == .attention ? 250 : 600))
            guard !Task.isCancelled else { return }
            self?.flash = nil
        }
    }

    /// The name of the app the center reads, when it opened at the pointer and not at the dot.
    var subject: String?
    /// Kept places that stayed empty.
    var gone: Set<Int> = []
    var waiting: Set<Int> { Set(actions.indices.filter { actions[$0].isWaiting }).subtracting(gone) }
    func canPick(_ index: Int?) -> Int? { index.flatMap { actions.indices.contains($0) && !actions[$0].isWaiting ? $0 : nil } }
    @ObservationIgnored var onPress: () -> Void = {}
    @ObservationIgnored var onPick: (Int) -> Void = { _ in }
}

private enum Ink {
    static let body = MiniBoxTheme.Obsidian.elevated
    static let lifted = MiniBoxTheme.Obsidian.raised
    static let rim = MiniBoxTheme.Obsidian.faint.opacity(0.75)
    static let radar = MiniBoxTheme.PlaceAccent.radar.color
    static let chat = MiniBoxTheme.PlaceAccent.chat.color
}

// MARK: - Dot

/// A mid-tone outer rim holds its contrast on either wallpaper. Only live work spins.
struct MiniBoxCenterDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: MiniBoxCenterModel
    let scale: CGFloat
    /// The Center is drawn at Tiago's reading scale (`scale`), so its words use the same scale through the type API.
    var metrics: MiniBoxScaleMetrics { MiniBoxScaleMetrics(text: Double(scale)) }

    private var active: Bool { model.isOpen && model.subject == nil }
    private var success: Bool { model.flash == .success }
    private var tint: Color {
        if success { return MiniBoxTheme.signalGreen }
        if model.badge > 0 { return Ink.radar }
        return model.working ? Ink.chat : .white
    }

    var body: some View {
        let side = 36 * scale
        Button(action: model.onPress) {
            ZStack {
                ripple
                Circle().fill(RadialGradient(colors: [Ink.chat.opacity(0.36), Ink.lifted, Ink.body],
                                             center: .topLeading, startRadius: 0, endRadius: side))
                    .background(Ink.body, in: Circle())
                Circle().strokeBorder(Ink.rim, lineWidth: 1.5 * scale)
                Circle().strokeBorder(LinearGradient(colors: [tint, tint.opacity(active ? 0.6 : 0.18), tint.opacity(0.7)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2 * scale)
                    .padding(1.5 * scale)
                if success {
                    Circle().strokeBorder(tint, lineWidth: 2 * scale).padding(1.5 * scale)
                        .shadow(color: tint, radius: 3 * scale)
                }
                if model.working { CenterWorkingRim(scale: scale, still: reduceMotion).transition(.identity) }
                core
            }
            .frame(width: side, height: side)
            .scaleEffect(active && !reduceMotion ? 1.1 : 1)
            .shadow(color: .black.opacity(0.4), radius: 4 * scale, y: 2 * scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: active)
        .animation(.easeOut(duration: 0.2), value: success)
        .miniBoxIconLabel(name: model.warning ?? "Abrir a Central do Veto")
        .accessibilityValue([model.warning ?? "", model.badge > 0 ? "\(model.badge) esperando você" : "", model.working ? "Pensando" : "", success ? "Concluído" : ""]
            .filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private var ripple: some View {
        let pulse = model.flash == .attention
        return Circle().strokeBorder(Ink.radar, lineWidth: 2 * scale)
            .scaleEffect(reduceMotion || pulse ? 1.14 : (active ? 1.29 : 1.42))
            .opacity(pulse ? 1 : 0)
            .animation(pulse ? nil : .easeOut(duration: 0.58), value: pulse)
    }

    @ViewBuilder private var core: some View {
        if model.warning != nil {
            let token = MiniBoxTheme.actionToken(for: .warning)
            Image(systemName: "exclamationmark.triangle.fill").font(metrics.font(15))
                .foregroundStyle(token.foregroundColor)
                .frame(width: 28 * scale, height: 28 * scale).background(token.backgroundColor, in: Circle())
        } else if model.badge > 0 {
            Text(model.badge > 99 ? "99+" : "\(model.badge)")
                .font(metrics.font(14, weight: .bold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.7).frame(width: 25 * scale)
                .foregroundStyle(Ink.radar)
        } else if success {
            Image(systemName: "checkmark").font(metrics.font(15, weight: .bold))
                .foregroundStyle(tint)
        } else {
            Circle().fill(LinearGradient(colors: [Ink.radar, Ink.chat], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 12 * scale, height: 12 * scale)
                .shadow(color: Ink.chat.opacity(0.6), radius: 4 * scale)
        }
    }
}

private struct CenterWorkingRim: View {
    let scale: CGFloat
    let still: Bool
    @State private var spinning = false

    var body: some View {
        Circle().trim(from: 0, to: 0.32)
            .stroke(Ink.chat, style: StrokeStyle(lineWidth: 3 * scale, lineCap: .round))
            .padding(-3 * scale)
            .shadow(color: Ink.chat.opacity(0.4), radius: 3 * scale)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .onChange(of: still, initial: true) { _, calm in
                withAnimation(calm ? nil : .linear(duration: 2.6).repeatForever(autoreverses: false)) {
                    spinning = !calm
                }
            }
    }
}

// MARK: - Bloom

/// The actions leave the dot as drops of the same liquid and take the form that fits the place. It fills the screen area.
struct MiniBoxCenterBloom: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: MiniBoxCenterModel

    var body: some View {
        if let layout = model.layout, model.drops.count == model.actions.count, layout.slots.count == model.actions.count {
            let points = model.drops.map { local($0.point, layout) }
            let openProgress = max(0, min(1, model.drops.first?.size ?? 0))
            ZStack(alignment: .topLeading) {
                liquid(layout, points)
                if model.isOpen, !reduceMotion {
                    bloomHalo(layout, progress: openProgress)
                }
                if let subject = model.subject { hub(subject, layout) }
                if let hot = model.hot, points.indices.contains(hot), model.isOpen {
                    thread(layout, to: points[hot], color: model.actions[hot].color)
                }
                ForEach(Array(model.actions.enumerated()), id: \.offset) { index, action in
                    row(action, index, layout, at: points[index])
                }
            }
            .frame(width: layout.area.width, height: layout.area.height)
        }
    }

    private func local(_ point: CGPoint, _ layout: MiniBoxCenterLayout) -> CGPoint {
        CGPoint(x: point.x - layout.area.minX, y: layout.area.maxY - point.y)
    }

    /// The middle of a center that opened at the pointer: what it reads, and that it still thinks.
    private func hub(_ subject: String, _ layout: MiniBoxCenterLayout) -> some View {
        let size = model.drops.first?.size ?? 0, center = local(layout.dot, layout)
        return ZStack {
            Circle().fill(LinearGradient(colors: [Ink.radar, Ink.chat], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 8 * layout.scale, height: 8 * layout.scale)
            if !model.waiting.isEmpty, !reduceMotion {
                Image(systemName: "circle.dotted").font(layout.metrics.font(22, weight: .medium)).foregroundStyle(.mint)
                    .symbolEffect(.variableColor.iterative.reversing)
            }
            if layout.form == .ring, !subject.isEmpty {
                Text(subject).font(layout.metrics.font(10.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.white).padding(.horizontal, 7 * layout.scale).padding(.vertical, 2.5 * layout.scale)
                    .background(Ink.body.opacity(0.94), in: Capsule())
                    .frame(maxWidth: 104 * layout.scale).offset(y: 30 * layout.scale)
            }
        }
        .opacity(min(1, max(0, size * 1.8))).position(center)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func liquid(_ layout: MiniBoxCenterLayout, _ points: [CGPoint]) -> some View {
        let dot = local(layout.dot, layout)
        let sizes = model.drops.map { max(0, min(1, $0.size)) * layout.radius }
        // Only the part of the screen with drops is drawn.
        let box = points.reduce(CGRect(origin: dot, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
            .insetBy(dx: -64 * layout.scale, dy: -64 * layout.scale)
        return Canvas { context, _ in
            context.addFilter(.alphaThreshold(min: 0.5, color: Ink.body))
            context.addFilter(.blur(radius: 7 * layout.scale))
            context.drawLayer { layer in
                for (center, radius) in zip([dot] + points, [15 * layout.scale] + sizes) where radius > 0.5 {
                    let circle = CGRect(x: center.x - box.minX - radius, y: center.y - box.minY - radius, width: radius * 2, height: radius * 2)
                    layer.fill(Path(ellipseIn: circle), with: .color(.white))
                }
            }
        }
        .frame(width: box.width, height: box.height)
        .shadow(color: .black.opacity(0.5), radius: 9 * layout.scale, y: 4 * layout.scale)
        .position(x: box.midX, y: box.midY)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Soft luminous halo expanding smoothly from the dot as the liquid drops bloom outward.
    private func bloomHalo(_ layout: MiniBoxCenterLayout, progress: CGFloat) -> some View {
        let center = local(layout.dot, layout)
        let ringSize = (36 + progress * 86) * layout.scale
        let fade = max(0, min(1, (1 - abs(progress - 0.55) * 1.45))) * 0.42
        return Circle()
            .stroke(
                LinearGradient(colors: [Ink.radar, Ink.chat, MiniBoxTheme.signalGreen], startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1.5 * layout.scale
            )
            .frame(width: ringSize, height: ringSize)
            .blur(radius: 1.2 * layout.scale)
            .opacity(fade)
            .position(center)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// A dual-layer luminous fiber from the dot to the action under the pointer.
    private func thread(_ layout: MiniBoxCenterLayout, to end: CGPoint, color: Color) -> some View {
        let start = local(layout.dot, layout)
        let isSideways = layout.form == .column || layout.form == .fan
        let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let curve = Path { path in
            path.move(to: start)
            path.addCurve(to: end, control1: isSideways ? CGPoint(x: middle.x, y: start.y) : CGPoint(x: start.x, y: middle.y),
                          control2: isSideways ? CGPoint(x: middle.x, y: end.y) : CGPoint(x: end.x, y: middle.y))
        }
        return ZStack {
            curve
                .stroke(color.opacity(0.32), style: StrokeStyle(lineWidth: 7 * layout.scale, lineCap: .round))
                .blur(radius: 4 * layout.scale)
            curve
                .stroke(
                    LinearGradient(colors: [color.opacity(0.65), color, .white.opacity(0.95)], startPoint: .leading, endPoint: .trailing),
                    style: StrokeStyle(lineWidth: 2.2 * layout.scale, lineCap: .round)
                )
        }
        .shadow(color: color.opacity(0.85), radius: 6 * layout.scale)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    @ViewBuilder
    private func row(_ action: MiniBoxCenterAction, _ index: Int, _ layout: MiniBoxCenterLayout, at point: CGPoint) -> some View {
        let drop = model.drops[index]
        let isHot = model.hot == index
        let side = layout.slots[index].name
        let quick: Animation? = reduceMotion ? nil : MiniBoxTheme.Motion.pop
        // The name starts near its icon and slides out.
        let gap = (layout.radius * max(1, drop.size) + 8 * layout.scale) - (1 - drop.name) * 12 * layout.scale
        let isOtherHot = model.hot != nil && !isHot
        let anchor = CGPoint(x: point.x + side.x * gap, y: point.y + side.y * gap)
        let area = CGRect(origin: .zero, size: layout.area.size)
        Button { model.onPick(index) } label: {
            bubble(action, isHot, layout).frame(width: layout.radius * 2, height: layout.radius * 2)
                .animation(quick, value: isHot)
                .scaleEffect(max(0.01, drop.size))
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: action.isWaiting ? "Pensando" : action.title,
                          shortcut: action.isWaiting ? nil : String(action.key).uppercased())
        .position(point)
        .zIndex(isHot ? 2 : 0)
        .accessibilityHint(action.detail)
        .accessibilityHidden(model.gone.contains(index))
        Color.clear.frame(width: 0, height: 0)
            .overlay(alignment: side.alignment) {
                label(action, isHot, layout, isStacked: layout.form == .row)
                    .animation(quick, value: isHot)
                    .opacity(isOtherHot && side.isVertical && layout.form == .row ? 0.35 : 1)
                    .animation(quick, value: isOtherHot)
                    .visualEffect { content, proxy in
                        let x = anchor.x - (1 - side.x) * proxy.size.width / 2
                        let y = anchor.y - (1 - side.y) * proxy.size.height / 2
                        let frame = CGRect(origin: CGPoint(x: x, y: y), size: proxy.size)
                        let safe = FluidSpatialLayout.clamp(frame, to: area, margin: 8)
                        return content.offset(x: safe.minX - x, y: safe.minY - y)
                    }
            }
            .position(anchor)
            .opacity(drop.name)
            .zIndex(isHot ? 3 : 1)
            .accessibilityHidden(true)
    }

    private func bubble(_ action: MiniBoxCenterAction, _ isHot: Bool, _ layout: MiniBoxCenterLayout) -> some View {
        ZStack {
            if isHot {
                Circle()
                    .fill(action.color.opacity(0.28))
                    .frame(width: layout.radius * 2.55, height: layout.radius * 2.55)
                    .blur(radius: 8 * layout.scale)
            }
            Circle().fill(isHot ? action.color : Ink.lifted)
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: isHot
                            ? [.white.opacity(0.92), action.color]
                            : [.white.opacity(0.26), action.color.opacity(0.42)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: (isHot ? 1.6 : 1.1) * layout.scale
                )
            Image(systemName: action.symbol).font(layout.metrics.font(15.5, weight: .semibold))
                .foregroundStyle(isHot ? Ink.body : action.color)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: isHot)
                .symbolEffect(.bounce, value: action.isWaiting && !reduceMotion)
        }
        .shadow(color: isHot ? action.color.opacity(0.70) : .black.opacity(0.35), radius: (isHot ? 14 : 6) * layout.scale, y: (isHot ? 0 : 2) * layout.scale)
        .overlay(alignment: .topTrailing) {
            if action.badge > 0 {
                Text("\(action.badge)").font(layout.metrics.font(10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Ink.body).padding(.horizontal, 4.5 * layout.scale)
                    .frame(minWidth: 17 * layout.scale, minHeight: 17 * layout.scale)
                    .background(isHot ? Color.white : action.color, in: Capsule())
                    .offset(x: 5 * layout.scale, y: -4 * layout.scale)
            }
        }
    }

    /// In a row the names sit in two short lines. The one under the pointer opens and says what it does.
    private func label(_ action: MiniBoxCenterAction, _ isHot: Bool, _ layout: MiniBoxCenterLayout, isStacked: Bool) -> some View {
        HStack(spacing: 9 * layout.scale) {
            VStack(alignment: isStacked && !isHot ? .center : .leading, spacing: 1 * layout.scale) {
                Text(isStacked && !isHot ? action.title.replacingFirstSpace : action.title)
                    .font(layout.metrics.font(isStacked && !isHot ? 12 : 13, weight: .semibold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                if isHot {
                    Text(action.detail).font(layout.metrics.font(11)).foregroundStyle(.white.opacity(0.76))
                }
            }
            if !action.shortcut.isEmpty, isHot || !isStacked {
                Text(action.shortcut).font(layout.metrics.font(11, weight: .medium, design: .rounded))
                    .foregroundStyle(isHot ? action.color : .white.opacity(0.62))
            }
        }
        .frame(maxWidth: MiniBoxCenterLayout.nameLength * layout.scale)
        .fixedSize()
        .padding(.horizontal, (isStacked && !isHot ? 8 : 11) * layout.scale).padding(.vertical, 5.5 * layout.scale)
        .background(isHot ? Ink.lifted : Ink.body.opacity(0.94), in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card * layout.scale, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card * layout.scale, style: .continuous)
            .strokeBorder(isHot ? action.color.opacity(0.6) : .white.opacity(0.1)))
        .shadow(color: .black.opacity(0.35), radius: 6 * layout.scale, y: 2 * layout.scale)
    }
}

private extension String {
    var replacingFirstSpace: String {
        guard let space = firstIndex(of: " ") else { return self }
        return String(self[..<space]) + "\n" + self[index(after: space)...]
    }
}

private extension MiniBoxCenterLayout.NameSide {
    /// The name grows away from its icon.
    var alignment: Alignment {
        switch self { case .left: .trailing; case .right: .leading; case .above: .bottom; case .below: .top }
    }
    var x: CGFloat { self == .left ? -1 : self == .right ? 1 : 0 }
    /// Down is positive in a view.
    var y: CGFloat { self == .above ? -1 : self == .below ? 1 : 0 }
    var isVertical: Bool { self == .above || self == .below }
}
