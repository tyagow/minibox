import CoreGraphics
import Foundation

/// One way to look at the same diagram.
public enum MiniBoxDiagramLens: String, Sendable {
    case flow, steps, lanes, bars

    public static func all(for diagram: MiniBoxDiagram) -> [Self] {
        switch diagram.kind {
        case .flow: diagram.groups.count > 1 ? [.flow, .steps, .lanes] : [.flow, .steps]
        case .mindmap: [.steps, .flow]
        case .sequence: [.lanes, .steps]
        case .timeline: diagram.groups.count > 1 ? [.steps, .lanes] : [.steps]
        case .pie: [.bars]
        }
    }

    public func title(for kind: MiniBoxDiagram.Kind) -> String {
        switch self {
        case .flow: "Fluxo"
        case .steps: kind == .timeline ? "Linha do tempo" : kind == .mindmap ? "Ramos" : "Passo a passo"
        case .lanes: kind == .sequence ? "Quem faz o quê" : "Colunas"
        case .bars: "Barras"
        }
    }

    public var symbol: String {
        switch self {
        case .flow: "point.topleft.down.to.point.bottomright.curvepath"
        case .steps: "list.number"
        case .lanes: "rectangle.split.3x1"
        case .bars: "chart.bar.xaxis"
        }
    }
}

/// Where everything goes. Pure arithmetic: same diagram, lens and width, same result.
public struct MiniBoxDiagramLayout: Equatable, Sendable {
    public struct Route: Equatable, Sendable {
        public var edge: Int?
        public var points: [CGPoint]
        public var isSideways = false

        public init(edge: Int? = nil, points: [CGPoint], isSideways: Bool = false) {
            self.edge = edge
            self.points = points
            self.isSideways = isSideways
        }
    }

    public struct Heading: Equatable, Sendable {
        public let text: String
        public let rect: CGRect

        public init(text: String, rect: CGRect) {
            self.text = text
            self.rect = rect
        }
    }

    public private(set) var size = CGSize.zero
    public private(set) var frames: [String: CGRect] = [:]
    public private(set) var routes: [Route] = []
    public private(set) var headings: [Heading] = []
    /// Second line of a node, such as "Sim → passo 4".
    public private(set) var notes: [String: String] = [:]
    public private(set) var badges: [String: CGPoint] = [:]

    public static let inset = CGSize(width: 12, height: 9)

    /// `measure` returns the height of a text in a width. `unit` follows the text size.
    public init(_ diagram: MiniBoxDiagram, lens: MiniBoxDiagramLens, width: CGFloat, unit: CGFloat,
                measure: (_ text: String, _ width: CGFloat, _ isNote: Bool) -> CGFloat) {
        for node in diagram.nodes { notes[node.id] = node.detail?.isEmpty == false ? node.detail : nil }
        func height(_ node: MiniBoxDiagram.Node, _ note: String?, _ width: CGFloat) -> CGFloat {
            let text = width - Self.inset.width * 2 * unit - (node.shape == .step ? 0 : 18 * unit)
            let extra = note.map { measure($0, width - Self.inset.width * 2 * unit, true) + 3 * unit } ?? 0
            return ceil(measure(node.label, max(40, text), false) + extra + Self.inset.height * 2 * unit)
        }
        switch lens {
        case .flow: flow(diagram, width, unit, height)
        case .steps: steps(diagram, width, unit, height)
        case .lanes: lanes(diagram, width, unit, height)
        case .bars:
            var y: CGFloat = 0
            for node in diagram.nodes {
                frames[node.id] = CGRect(x: 0, y: y, width: width, height: height(node, notes[node.id], width * 0.72) + 4 * unit)
                y = frames[node.id]!.maxY + 8 * unit
            }
            size = CGSize(width: width, height: max(0, y - 8 * unit))
        }
    }

    // MARK: Filling a stage

    /// Where an edge's label sits: the middle of its first segment, or beside a route that goes round the side.
    public static func labelCenter(of route: Route) -> CGPoint {
        let points = route.points
        guard points.count > 1 else { return points.first ?? .zero }
        if route.isSideways, points.count > 2 {
            return CGPoint(x: (points[0].x + points[2].x) / 8 + (points[1].x + 8) * 0.75, y: points[1].y)
        }
        return CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2)
    }

    /// The box around what is drawn: cells, headings, lines, step badges and edge labels. `size` can be wider (the
    /// flow spreads over the whole width it was given); this is only the part that holds ink. A label's width is
    /// estimated from its length, because the layout measures heights only.
    public func contentBounds(unit: CGFloat, edgeLabels: [Int: String] = [:]) -> CGRect {
        var box = CGRect.null
        for frame in frames.values { box = box.union(frame) }
        for heading in headings { box = box.union(heading.rect) }
        for route in routes {
            for point in route.points { box = box.union(CGRect(origin: point, size: .zero).insetBy(dx: -2 * unit, dy: -2 * unit)) }
            if let edge = route.edge, let label = edgeLabels[edge], !label.isEmpty {
                let center = Self.labelCenter(of: route)
                let width = CGFloat(label.count) * 6.6 * unit + 12, height = 18 * unit
                box = box.union(CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height))
            }
        }
        for point in badges.values { box = box.union(CGRect(x: point.x - 11 * unit, y: point.y - 11 * unit, width: 22 * unit, height: 22 * unit)) }
        return box.isNull ? CGRect(origin: .zero, size: size) : box.integral
    }

    /// How many times larger to draw so the drawing fills `room`: the largest factor in `range` whose content fits.
    /// `make` lays the diagram out at one factor (its text and gaps grow with it, so the text stays sharp). When the
    /// drawing does not fit even at the smallest factor, the smallest is returned and the room scrolls.
    public static func fillFactor(in room: CGSize, range: ClosedRange<CGFloat>, edgeLabels: [Int: String] = [:],
                                  unit: (CGFloat) -> CGFloat, make: (CGFloat) -> MiniBoxDiagramLayout) -> CGFloat {
        guard room.width > 0, room.height > 0 else { return 1 }
        func fits(_ factor: CGFloat) -> Bool {
            let box = make(factor).contentBounds(unit: unit(factor), edgeLabels: edgeLabels)
            return box.width <= room.width && box.height <= room.height
        }
        if fits(range.upperBound) { return range.upperBound }
        guard fits(range.lowerBound) else { return range.lowerBound }
        var low = range.lowerBound, high = range.upperBound
        for _ in 0..<10 {
            let middle = (low + high) / 2
            if fits(middle) { low = middle } else { high = middle }
        }
        return max(range.lowerBound, (low * 100).rounded(.down) / 100)
    }

    private mutating func steps(_ diagram: MiniBoxDiagram, _ width: CGFloat, _ unit: CGFloat,
                                _ height: (MiniBoxDiagram.Node, String?, CGFloat) -> CGFloat) {
        let order = diagram.order
        let number = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset + 1) })
        let nodes = Dictionary(uniqueKeysWithValues: diagram.nodes.map { ($0.id, $0) })
        if diagram.kind == .flow {
            for id in order {
                let out = diagram.edges.filter { $0.from == id }
                let isPlain = out.count == 1 && out[0].label.isEmpty && number[out[0].to] == number[id]! + 1
                if !isPlain, !out.isEmpty {
                    notes[id] = out.map { ($0.label.isEmpty ? "" : $0.label + " ") + "→ passo \(number[$0.to] ?? 0)" }.joined(separator: "   ")
                }
            }
        }
        let gutter = 34 * unit
        var y: CGFloat = 0, group: String?, last: CGPoint?
        for id in order {
            guard let node = nodes[id] else { continue }
            if let name = node.group, name != group, diagram.kind != .sequence {
                headings.append(Heading(text: name, rect: CGRect(x: gutter, y: y, width: width - gutter, height: 20 * unit)))
                y += 24 * unit
                group = name
            }
            let left = gutter + CGFloat(min(node.depth, 5)) * 20 * unit
            if diagram.kind == .sequence, let name = node.group {
                let target = node.detail ?? ""
                notes[id] = target.hasPrefix("para ") ? name + " " + target : [name, target].filter { !$0.isEmpty }.joined(separator: " · ")
            }
            let frame = CGRect(x: left, y: y, width: max(80, width - left), height: height(node, notes[node.id], max(80, width - left)))
            frames[id] = frame
            let dot = CGPoint(x: left - gutter / 2, y: frame.minY + min(frame.height / 2, 18 * unit))
            badges[id] = dot
            if let last, diagram.kind != .mindmap { routes.append(Route(edge: nil, points: [last, dot])) }
            last = dot
            y = frame.maxY + 8 * unit
        }
        size = CGSize(width: width, height: max(0, y - 8 * unit))
    }

    private mutating func lanes(_ diagram: MiniBoxDiagram, _ width: CGFloat, _ unit: CGFloat,
                                _ height: (MiniBoxDiagram.Node, String?, CGFloat) -> CGFloat) {
        let names = diagram.nodes.contains { $0.group == nil } ? diagram.groups + ["Outros"] : diagram.groups
        let gap = 14 * unit, count = CGFloat(max(1, names.count))
        let column = max(118 * unit, (width - gap * (count - 1)) / count)
        var bottoms = [CGFloat](repeating: 30 * unit, count: names.count)
        for (index, name) in names.enumerated() {
            headings.append(Heading(text: name, rect: CGRect(x: CGFloat(index) * (column + gap), y: 0, width: column, height: 22 * unit)))
        }
        for id in diagram.order {
            guard let node = diagram.nodes.first(where: { $0.id == id }),
                  let index = names.firstIndex(of: node.group ?? "Outros") else { continue }
            // In a conversation the time goes down, so each message starts below the one before.
            let y = diagram.kind == .sequence ? bottoms.max() ?? 0 : bottoms[index]
            let frame = CGRect(x: CGFloat(index) * (column + gap), y: y, width: column, height: height(node, notes[node.id], column))
            frames[id] = frame
            bottoms[index] = frame.maxY + 10 * unit
        }
        for (index, edge) in diagram.edges.enumerated() {
            guard let from = frames[edge.from], let to = frames[edge.to] else { continue }
            if from.minX == to.minX {
                guard to.minY > from.maxY, to.minY - from.maxY < 12 * unit else { continue }
                routes.append(Route(edge: index, points: [CGPoint(x: from.midX, y: from.maxY), CGPoint(x: to.midX, y: to.minY)]))
            } else if diagram.kind == .sequence {
                routes.append(Route(edge: index, points: [CGPoint(x: from.midX, y: from.maxY), CGPoint(x: to.midX, y: to.minY)]))
            } else {
                let isRight = to.minX > from.minX
                routes.append(Route(edge: index, points: [CGPoint(x: isRight ? from.maxX : from.minX, y: from.midY),
                                                          CGPoint(x: isRight ? to.minX : to.maxX, y: to.midY)], isSideways: true))
            }
        }
        size = CGSize(width: count * column + (count - 1) * gap, height: max(0, (bottoms.max() ?? 0) - 10 * unit))
    }

    /// Rows by distance from the start. An edge that skips rows gets an empty cell in each, so it never crosses a step.
    private mutating func flow(_ diagram: MiniBoxDiagram, _ width: CGFloat, _ unit: CGFloat,
                               _ height: (MiniBoxDiagram.Node, String?, CGFloat) -> CGFloat) {
        struct Cell { let id: String; let isReal: Bool; var x: CGFloat = 0 }
        let rank = diagram.ranks, back = diagram.backEdges
        var rows = [[Cell]](repeating: [], count: (rank.values.max() ?? 0) + 1)
        for node in diagram.nodes { rows[rank[node.id] ?? 0].append(Cell(id: node.id, isReal: true)) }
        var links: [(String, String)] = [], paths: [Int: [String]] = [:]
        for (index, edge) in diagram.edges.enumerated() where !back.contains(index) {
            guard let from = rank[edge.from], let to = rank[edge.to] else { continue }
            var path = [edge.from]
            for row in (from + 1)..<max(from + 1, to) {
                path.append("·\(index)·\(row)")
                rows[row].append(Cell(id: path[path.count - 1], isReal: false))
            }
            path.append(edge.to)
            paths[index] = path
            links += zip(path, path.dropFirst())
        }
        let above = Dictionary(grouping: links, by: \.1).mapValues { $0.map(\.0) }
        let below = Dictionary(grouping: links, by: \.0).mapValues { $0.map(\.1) }

        for pass in 0..<6 {
            let isDown = pass.isMultiple(of: 2)
            for row in isDown ? Array(rows.indices.dropFirst()) : rows.indices.dropLast().reversed() {
                let other = Dictionary(uniqueKeysWithValues: rows[row + (isDown ? -1 : 1)].enumerated().map { ($0.element.id, CGFloat($0.offset)) })
                let keyed = rows[row].enumerated().map { offset, cell in
                    let near = ((isDown ? above : below)[cell.id] ?? []).compactMap { other[$0] }
                    return (near.isEmpty ? CGFloat(offset) : near.reduce(0, +) / CGFloat(near.count), offset, cell)
                }
                rows[row] = keyed.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
            }
        }

        let gap = 18 * unit, thin = 16 * unit, side = back.isEmpty ? 0 : 26 * unit
        let room = max(120 * unit, width - side)
        let fits = rows.map { row -> CGFloat in
            let real = CGFloat(row.filter(\.isReal).count), empty = CGFloat(row.count) - real
            return real == 0 ? .infinity : (room - empty * thin - CGFloat(row.count - 1) * gap) / real
        }
        let cell = min(230 * unit, max(112 * unit, fits.min() ?? 0))
        func span(_ item: Cell) -> CGFloat { item.isReal ? cell : thin }
        let total = max(room, rows.map { row in row.map(span).reduce(0, +) + CGFloat(row.count - 1) * gap }.max() ?? 0)

        var x: [String: CGFloat] = [:]
        func place(_ row: Int, _ wanted: [CGFloat]) {
            let items = rows[row]
            guard !items.isEmpty else { return }
            var low = wanted, high = wanted
            for i in items.indices {
                let floor = i == 0 ? span(items[i]) / 2 : low[i - 1] + (span(items[i - 1]) + span(items[i])) / 2 + gap
                low[i] = max(low[i], floor)
            }
            for i in items.indices.reversed() {
                let ceiling = i == items.count - 1 ? total - span(items[i]) / 2 : high[i + 1] - (span(items[i + 1]) + span(items[i])) / 2 - gap
                high[i] = min(high[i], ceiling)
            }
            var middle = zip(low, high).map { ($0 + $1) / 2 }
            for i in items.indices.reversed() {
                let ceiling = i == items.count - 1 ? total - span(items[i]) / 2 : middle[i + 1] - (span(items[i + 1]) + span(items[i])) / 2 - gap
                middle[i] = min(middle[i], ceiling)
            }
            for i in items.indices {
                let floor = i == 0 ? span(items[i]) / 2 : middle[i - 1] + (span(items[i - 1]) + span(items[i])) / 2 + gap
                middle[i] = max(middle[i], floor)
                x[items[i].id] = middle[i]
            }
        }
        for row in rows.indices {
            let used = rows[row].map(span).reduce(0, +) + CGFloat(rows[row].count - 1) * gap
            var cursor = (total - used) / 2
            place(row, rows[row].map { item in defer { cursor += span(item) + gap }; return cursor + span(item) / 2 })
        }
        for pass in 0..<8 {
            let isDown = pass.isMultiple(of: 2)
            for row in isDown ? Array(rows.indices) : rows.indices.reversed() {
                place(row, rows[row].map { item in
                    let near = ((isDown ? above : below)[item.id] ?? []).compactMap { x[$0] }
                    return near.isEmpty ? x[item.id] ?? 0 : near.reduce(0, +) / CGFloat(near.count)
                })
            }
        }

        let nodes = Dictionary(uniqueKeysWithValues: diagram.nodes.map { ($0.id, $0) })
        var y: CGFloat = 0, middles: [String: CGFloat] = [:]
        for (index, row) in rows.enumerated() {
            let tall = row.compactMap { nodes[$0.id] }.map { height($0, notes[$0.id], cell) }.max() ?? 0
            for item in row {
                if let node = nodes[item.id] {
                    let own = height(node, notes[node.id], cell)
                    frames[item.id] = CGRect(x: x[item.id]! - cell / 2, y: y + (tall - own) / 2, width: cell, height: own)
                }
                middles[item.id] = y + tall / 2
            }
            let hasLabel = diagram.edges.contains { !$0.label.isEmpty && rank[$0.from] == index }
            y += tall + (hasLabel ? 46 : 30) * unit
            if index == rows.count - 1 { y -= (hasLabel ? 46 : 30) * unit }
        }
        size = CGSize(width: total + side, height: y)
        for (index, edge) in diagram.edges.enumerated() {
            guard let from = frames[edge.from], let to = frames[edge.to] else { continue }
            if let path = paths[index] {
                let inner = path.dropFirst().dropLast().map { CGPoint(x: x[$0]!, y: middles[$0]!) }
                routes.append(Route(edge: index, points: [CGPoint(x: from.midX, y: from.maxY)] + inner + [CGPoint(x: to.midX, y: to.minY)]))
            } else {
                let outside = total + side - 8 * unit
                routes.append(Route(edge: index, points: [CGPoint(x: from.maxX, y: from.midY), CGPoint(x: outside, y: (from.midY + to.midY) / 2),
                                                          CGPoint(x: to.maxX, y: to.midY)], isSideways: true))
            }
        }
    }
}
