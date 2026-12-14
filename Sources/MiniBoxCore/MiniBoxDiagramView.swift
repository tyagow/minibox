import AppKit
import SwiftUI

/// Draws a diagram with native views. The same steps slide from one lens to the other, so the eye never loses them.
public struct MiniBoxDiagramView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let diagram: MiniBoxDiagram
    private let source: String
    private let accent: Color
    private let onOpen: (() -> Void)?
    private let onAsk: ((String) -> Void)?
    @State private var chosen: MiniBoxDiagramLens?
    @State private var focus: String?
    @State private var hovered: String?
    @State private var width: CGFloat = 0

    public init(_ diagram: MiniBoxDiagram, source: String, accent: Color, lens: MiniBoxDiagramLens? = nil, onOpen: (() -> Void)? = nil, onAsk: ((String) -> Void)? = nil) {
        self.diagram = diagram
        self.source = source
        self.accent = accent
        self.onOpen = onOpen
        self.onAsk = onAsk
        _chosen = State(initialValue: lens)
    }

    private var lenses: [MiniBoxDiagramLens] { MiniBoxDiagramLens.all(for: diagram) }
    private var lens: MiniBoxDiagramLens { chosen.flatMap { lenses.contains($0) ? $0 : nil } ?? lenses[0] }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84) }

    public var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(12)) {
            HStack(spacing: metrics.space(8)) {
                if let title = diagram.title {
                    Text(title).font(metrics.font(.body).weight(.semibold)).foregroundStyle(.white.opacity(0.92)).lineLimit(2)
                    Spacer(minLength: 0)
                }
                MiniBoxToolDock(groups: tools, hovered: $hovered, size: 28, isFramed: false, labelEdge: .bottom)
            }
            .zIndex(2)
            if width > 0 {
                let layout = layout(width)
                if layout.size.width > width + 1 {
                    ScrollView(.horizontal) { scene(layout).padding(.bottom, metrics.space(10)) }
                } else {
                    scene(layout).frame(maxWidth: .infinity)
                }
            }
            if let focus { walker(focus) }
        }
        // Without the minimum, the drawing sets its own width and the view never gets narrower again.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = $0 }
        .focusable().focusEffectDisabled()
        .onKeyPress(.rightArrow) { walk(1) }
        .onKeyPress(.leftArrow) { walk(-1) }
        .onKeyPress(.escape) {
            guard focus != nil else { return .ignored }
            select(nil)
            return .handled
        }
    }

    private var tools: [[MiniBoxDockItem]] {
        let views = lenses.map { item in
            MiniBoxDockItem(id: "lens." + item.rawValue, symbol: item.symbol, title: item.title(for: diagram.kind), color: accent,
                          isOn: lens == item, isExclusive: true) { withAnimation(spring) { chosen = item } }
        }
        var actions = [MiniBoxDockItem(id: "walk", symbol: "play", title: "Percorrer", hint: "← →", color: MiniBoxTheme.signalAmber,
                                     isOn: focus != nil) { if focus == nil { _ = walk(1) } else { select(nil) } }]
        actions.append(.init(id: "image", symbol: "photo", title: "Copiar imagem", action: copyImage))
        actions.append(.init(id: "source", symbol: "doc.on.doc", title: "Copiar Mermaid") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(source, forType: .string)
            ToastHUD.shared.show(title: "Mermaid copiado", symbolName: "doc.on.clipboard", accent: accent)
        })
        if let onOpen {
            actions.append(.init(id: "open", symbol: "arrow.up.left.and.arrow.down.right", title: "Abrir ao lado", action: onOpen))
        }
        return [views, actions]
    }

    // MARK: Drawing

    private func layout(_ width: CGFloat) -> MiniBoxDiagramLayout {
        let label = NSFont.systemFont(ofSize: 12.5 * metrics.text, weight: .medium)
        let note = NSFont.systemFont(ofSize: 11 * metrics.text)
        return MiniBoxDiagramLayout(diagram, lens: lens, width: width, unit: metrics.text) { text, width, isNote in
            let box = CGSize(width: width - 1, height: .greatestFiniteMagnitude)
            let font = isNote ? note : label
            return ceil((text as NSString).boundingRect(with: box, options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                        attributes: [.font: font]).height)
        }
    }

    private func scene(_ layout: MiniBoxDiagramLayout) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(layout.headings.indices, id: \.self) { index in
                let heading = layout.headings[index]
                Text(heading.text).font(metrics.font(.callout).weight(.semibold)).foregroundStyle(accent).lineLimit(1)
                    .frame(width: heading.rect.width, height: heading.rect.height, alignment: .leading)
                    .offset(x: heading.rect.minX, y: heading.rect.minY)
            }
            ForEach(layout.routes.indices, id: \.self) { route(layout.routes[$0]) }
            ForEach(Array(diagram.order.enumerated()), id: \.element) { index, id in
                if let point = layout.badges[id], diagram.kind != .mindmap { badge(index + 1, at: point, isLit: isLit(id)) }
            }
            ForEach(diagram.nodes) { node in
                if let frame = layout.frames[node.id] { cell(node, layout.notes[node.id], frame) }
            }
            ForEach(layout.routes.indices, id: \.self) { edgeLabel(layout.routes[$0]) }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .animation(spring, value: diagram.nodes.count)
    }

    private func route(_ route: MiniBoxDiagramLayout.Route) -> some View {
        let edge = route.edge.map { diagram.edges[$0] }
        let isOn = edge.map { $0.from == focus || $0.to == focus } ?? false
        let color = isOn ? accent : Color.white.opacity(focus == nil ? 0.34 : 0.14)
        let style = StrokeStyle(lineWidth: isOn ? 2 : 1.25, lineCap: .round, dash: edge?.isDashed == true ? [4, 4] : [])
        return ZStack(alignment: .topLeading) {
            MiniBoxDiagramLine(points: route.points, isSideways: route.isSideways).stroke(color, style: style)
            if edge != nil { MiniBoxDiagramArrow(points: route.points, isSideways: route.isSideways, size: 4.5 * metrics.text).fill(color) }
        }
        .accessibilityHidden(true)
    }

    private func edgeLabel(_ route: MiniBoxDiagramLayout.Route) -> some View {
        Group {
            if let index = route.edge, !diagram.edges[index].label.isEmpty, lens != .steps {
                let points = route.points
                let middle = route.isSideways && points.count > 2 ? CGPoint(x: (points[0].x + points[2].x) / 8 + (points[1].x + 8) * 0.75, y: points[1].y)
                    : CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2)
                Text(diagram.edges[index].label).font(metrics.font(.caption).weight(.medium)).foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 6).padding(.vertical, 1.5)
                    .background(Color(red: 0.10, green: 0.11, blue: 0.15), in: Capsule())
                    .position(middle)
            }
        }
    }

    private func badge(_ number: Int, at point: CGPoint, isLit: Bool) -> some View {
        Text("\(number)").font(metrics.font(.caption).weight(.semibold)).monospacedDigit().foregroundStyle(.black.opacity(0.82))
            .frame(width: 22 * metrics.text, height: 22 * metrics.text)
            .background(accent, in: Circle())
            .opacity(isLit ? 1 : 0.4)
            .position(point)
            .accessibilityHidden(true)
    }

    private func cell(_ node: MiniBoxDiagram.Node, _ note: String?, _ frame: CGRect) -> some View {
        let shape = RoundedRectangle(cornerRadius: node.shape == .terminal ? min(18 * metrics.text, frame.height / 2 - 1) : 9, style: .circular)
        let tint = node.shape == .decision ? MiniBoxTheme.signalAmber : node.shape == .terminal ? MiniBoxTheme.signalGreen : accent
        let isFocused = focus == node.id
        return Button { select(isFocused ? nil : node.id) } label: {
            VStack(alignment: .leading, spacing: 3 * metrics.text) {
                HStack(alignment: .firstTextBaseline, spacing: 5 * metrics.text) {
                    if node.shape != .step {
                        Image(systemName: node.shape == .decision ? "arrow.triangle.branch" : node.shape == .data ? "doc.text" : "circle.circle")
                            .font(.system(size: 10.5 * metrics.text, weight: .semibold)).foregroundStyle(tint)
                            .frame(width: 13 * metrics.text)
                    }
                    Text(node.label).font(metrics.font(12.5, weight: .medium)).foregroundStyle(.white.opacity(0.94))
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if let value = node.value {
                        Spacer(minLength: 8)
                        Text(share(value)).font(metrics.font(12.5, weight: .semibold)).monospacedDigit().foregroundStyle(accent)
                    }
                }
                if let note {
                    Text(note).font(metrics.font(.caption)).foregroundStyle(.white.opacity(0.68))
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, MiniBoxDiagramLayout.inset.width * metrics.text)
            .frame(width: frame.width, height: frame.height, alignment: .leading)
            .background(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Color(red: 0.115, green: 0.125, blue: 0.165)
                    if let value = node.value { accent.opacity(0.24).frame(width: frame.width * value / (largest ?? 1)) }
                    if isFocused { tint.opacity(0.2) }
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(tint.opacity(isFocused ? 0.95 : node.shape == .step ? 0.28 : 0.55), lineWidth: isFocused ? 1.75 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .opacity(isLit(node.id) ? 1 : 0.42)
        .position(x: frame.midX, y: frame.midY)
        .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
        .accessibilityLabel([node.label, note].compactMap { $0 }.joined(separator: ". "))
    }

    private var largest: Double? { diagram.nodes.compactMap(\.value).max() }

    private func share(_ value: Double) -> String {
        let total = diagram.nodes.compactMap(\.value).reduce(0, +)
        return total > 0 ? "\(Int((value / total * 100).rounded()))%" : ""
    }

    // MARK: Walking

    private func isLit(_ id: String) -> Bool {
        guard let focus, focus != id else { return true }
        return diagram.kind != .sequence && diagram.edges.contains { ($0.from == focus && $0.to == id) || ($0.to == focus && $0.from == id) }
    }

    private func select(_ id: String?) { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { focus = id } }

    private func walk(_ step: Int) -> KeyPress.Result {
        let order = diagram.order
        let index = focus.flatMap { order.firstIndex(of: $0) }.map { $0 + step } ?? 0
        guard order.indices.contains(index) else { return .ignored }
        select(order[index])
        return .handled
    }

    private func walker(_ id: String) -> some View {
        let order = diagram.order
        let index = order.firstIndex(of: id) ?? 0
        let label = diagram.nodes.first { $0.id == id }?.label ?? ""
        return HStack(spacing: metrics.space(8)) {
            arrow("chevron.left", "Anterior", isDisabled: index == 0) { _ = walk(-1) }
            Text("\(index + 1) de \(order.count)").font(metrics.font(.callout).weight(.semibold)).monospacedDigit()
            arrow("chevron.right", "Próximo", isDisabled: index == order.count - 1) { _ = walk(1) }
            Spacer(minLength: 0)
            if let onAsk {
                Button { onAsk("Explique “\(label)” deste diagrama, em poucas frases.") } label: {
                    Label("Explicar este ponto", systemImage: "bubble.left.and.text.bubble.right")
                        .padding(.horizontal, metrics.space(12)).frame(height: metrics.controlHeight(30))
                        .background(accent.opacity(0.2), in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).font(metrics.font(.callout).weight(.medium))
            }
        }
        .foregroundStyle(.white.opacity(0.88))
    }

    private func arrow(_ symbol: String, _ title: String, isDisabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: metrics.icon(13), weight: .semibold))
                .frame(width: metrics.controlHeight(34), height: metrics.controlHeight(30))
                .background(.white.opacity(0.08), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).disabled(isDisabled).opacity(isDisabled ? 0.35 : 1)
            .miniBoxIconLabel(name: title, shortcut: symbol == "chevron.left" ? "←" : "→")
    }

    private func copyImage() {
        let layout = layout(max(width, 320))
        let picture = scene(layout).padding(20).background(Color(red: 0.07, green: 0.08, blue: 0.11))
            .environment(\.miniboxScale, metrics).environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: picture)
        renderer.scale = 2
        guard let image = renderer.nsImage else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        ToastHUD.shared.show(title: "Imagem copiada", symbolName: "photo", accent: accent)
    }
}

/// A smooth line through the points.
private struct MiniBoxDiagramLine: Shape {
    let points: [CGPoint]
    let isSideways: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if isSideways, points.count == 3 {
            // Around the outside, back to an earlier step.
            path.addCurve(to: points[2], control1: CGPoint(x: points[1].x + 8, y: first.y), control2: CGPoint(x: points[1].x + 8, y: points[2].y))
            return path
        }
        for (from, to) in zip(points, points.dropFirst()) {
            let bend = isSideways ? CGSize(width: (to.x - from.x) / 2, height: 0) : CGSize(width: 0, height: (to.y - from.y) / 2)
            path.addCurve(to: to, control1: CGPoint(x: from.x + bend.width, y: from.y + bend.height),
                          control2: CGPoint(x: to.x - bend.width, y: to.y - bend.height))
        }
        return path
    }
}

private struct MiniBoxDiagramArrow: Shape {
    let points: [CGPoint]
    let isSideways: Bool
    let size: CGFloat

    func path(in rect: CGRect) -> Path {
        guard let tip = points.last, let first = points.first else { return Path() }
        let isLeft = isSideways && (points.count == 3 || tip.x < first.x)
        return Path { path in
            path.move(to: tip)
            if isSideways {
                let x = tip.x + (isLeft ? size * 1.6 : -size * 1.6)
                path.addLine(to: CGPoint(x: x, y: tip.y - size))
                path.addLine(to: CGPoint(x: x, y: tip.y + size))
            } else {
                path.addLine(to: CGPoint(x: tip.x - size, y: tip.y - size * 1.6))
                path.addLine(to: CGPoint(x: tip.x + size, y: tip.y - size * 1.6))
            }
            path.closeSubpath()
        }
    }
}
