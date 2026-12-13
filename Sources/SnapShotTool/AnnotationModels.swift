import AppKit
import CoreGraphics
import Foundation
import SwiftUI

public enum AnnotationTool: String, CaseIterable, Identifiable, Sendable {
    case select
    case pen
    case highlighter
    case arrow
    case line
    case rectangle
    case ellipse
    case text
    case pixelate
    case stepBadge

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .select: return "Selecionar e mover"
        case .pen: return "Caneta"
        case .highlighter: return "Marca-texto"
        case .arrow: return "Seta"
        case .line: return "Linha"
        case .rectangle: return "Retângulo"
        case .ellipse: return "Elipse"
        case .text: return "Texto"
        case .pixelate: return "Borrar"
        case .stepBadge: return "Número"
        }
    }

    public var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .text: return "textformat"
        case .pixelate: return "square.grid.3x3.fill"
        case .stepBadge: return "1.circle.fill"
        }
    }

    public var shortcutKey: String {
        switch self {
        case .select: return "V"
        case .pen: return "P"
        case .highlighter: return "H"
        case .arrow: return "A"
        case .line: return "L"
        case .rectangle: return "R"
        case .ellipse: return "O"
        case .text: return "T"
        case .pixelate: return "B"
        case .stepBadge: return "N"
        }
    }

    public static func from(character: String) -> AnnotationTool? {
        let upper = character.uppercased()
        return allCases.first(where: { $0.shortcutKey == upper })
    }
}

public struct AnnotationColor: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public var id: String { "\(r)-\(g)-\(b)-\(a)" }

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public var cgColor: CGColor {
        CGColor(red: r, green: g, blue: b, alpha: a)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    public var swiftUIColor: Color {
        Color(red: r, green: g, blue: b, opacity: a)
    }

    public static let crimson = AnnotationColor(r: 1.00, g: 0.23, b: 0.19)
    public static let orange  = AnnotationColor(r: 1.00, g: 0.58, b: 0.00)
    public static let yellow  = AnnotationColor(r: 1.00, g: 0.84, b: 0.04)
    public static let green   = AnnotationColor(r: 0.20, g: 0.78, b: 0.35)
    public static let blue    = AnnotationColor(r: 0.04, g: 0.52, b: 1.00)
    public static let purple  = AnnotationColor(r: 0.75, g: 0.35, b: 0.95)
    public static let white   = AnnotationColor(r: 1.00, g: 1.00, b: 1.00)
    public static let black   = AnnotationColor(r: 0.11, g: 0.11, b: 0.12)

    public static let palette: [AnnotationColor] = [
        .crimson, .orange, .yellow, .green, .blue, .purple, .white, .black
    ]
}

public enum AnnotationKind: Equatable, Sendable {
    case freehand(points: [CGPoint], isHighlighter: Bool)
    case arrow(start: CGPoint, end: CGPoint)
    case line(start: CGPoint, end: CGPoint)
    case rectangle(rect: CGRect, filled: Bool)
    case ellipse(rect: CGRect, filled: Bool)
    case text(origin: CGPoint, text: String, fontSize: CGFloat)
    case pixelate(rect: CGRect, blockSize: CGFloat)
    case stepBadge(center: CGPoint, number: Int, radius: CGFloat)
}

public struct Annotation: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var kind: AnnotationKind
    public var color: AnnotationColor
    public var strokeWidth: CGFloat

    public init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        color: AnnotationColor,
        strokeWidth: CGFloat
    ) {
        self.id = id
        self.kind = kind
        self.color = color
        self.strokeWidth = strokeWidth
    }

    public var boundingBox: CGRect {
        switch kind {
        case .freehand(let points, _):
            guard let first = points.first else { return .zero }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for pt in points {
                minX = min(minX, pt.x)
                maxX = max(maxX, pt.x)
                minY = min(minY, pt.y)
                maxY = max(maxY, pt.y)
            }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                .insetBy(dx: -max(strokeWidth, 8), dy: -max(strokeWidth, 8))

        case .arrow(let start, let end), .line(let start, let end):
            return CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            ).insetBy(dx: -max(strokeWidth * 2, 10), dy: -max(strokeWidth * 2, 10))

        case .rectangle(let rect, _), .ellipse(let rect, _), .pixelate(let rect, _):
            return rect.standardized.insetBy(dx: -max(strokeWidth, 4), dy: -max(strokeWidth, 4))

        case .text(let origin, let text, let fontSize):
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            let maxChars = max(1, lines.map(\.count).max() ?? 1)
            let estWidth = CGFloat(maxChars) * fontSize * 0.62 + 16
            let estHeight = CGFloat(max(1, lines.count)) * fontSize * 1.32 + 10
            return CGRect(x: origin.x - 4, y: origin.y - 4, width: estWidth, height: estHeight)

        case .stepBadge(let center, _, let radius):
            return CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            ).insetBy(dx: -3, dy: -3)
        }
    }

    public func hitTest(point: CGPoint, tolerance: CGFloat = 10) -> Bool {
        switch kind {
        case .freehand(let points, _):
            guard points.count >= 2 else {
                guard let only = points.first else { return false }
                return hypot(point.x - only.x, point.y - only.y) <= tolerance + strokeWidth
            }
            let thresh = max(tolerance, strokeWidth)
            for idx in 1..<points.count {
                if Self.distanceFromPoint(point, toSegment: points[idx - 1], points[idx]) <= thresh {
                    return true
                }
            }
            return false

        case .arrow(let start, let end), .line(let start, let end):
            return Self.distanceFromPoint(point, toSegment: start, end) <= max(tolerance, strokeWidth * 1.5)

        case .rectangle(let rect, let filled):
            let std = rect.standardized
            if filled {
                return std.insetBy(dx: -tolerance / 2, dy: -tolerance / 2).contains(point)
            }
            let outer = std.insetBy(dx: -max(tolerance, strokeWidth), dy: -max(tolerance, strokeWidth))
            let inner = std.insetBy(dx: max(tolerance, strokeWidth), dy: max(tolerance, strokeWidth))
            return outer.contains(point) && (!inner.isNull && !inner.isEmpty ? !inner.contains(point) : true)

        case .ellipse(let rect, let filled):
            let std = rect.standardized
            guard std.width > 1, std.height > 1 else { return false }
            let rx = std.width / 2
            let ry = std.height / 2
            let dx = (point.x - std.midX) / rx
            let dy = (point.y - std.midY) / ry
            let dist = hypot(dx, dy)
            if filled { return dist <= 1.12 }
            let margin = max(tolerance, strokeWidth) / min(rx, ry)
            return abs(dist - 1.0) <= max(0.18, margin)

        case .pixelate(let rect, _):
            return rect.standardized.insetBy(dx: -4, dy: -4).contains(point)

        case .text:
            return boundingBox.contains(point)

        case .stepBadge(let center, _, let radius):
            return hypot(point.x - center.x, point.y - center.y) <= radius + 6
        }
    }

    public func translated(dx: CGFloat, dy: CGFloat) -> Annotation {
        var copy = self
        switch kind {
        case .freehand(let points, let isHighlighter):
            copy.kind = .freehand(
                points: points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) },
                isHighlighter: isHighlighter
            )
        case .arrow(let start, let end):
            copy.kind = .arrow(
                start: CGPoint(x: start.x + dx, y: start.y + dy),
                end: CGPoint(x: end.x + dx, y: end.y + dy)
            )
        case .line(let start, let end):
            copy.kind = .line(
                start: CGPoint(x: start.x + dx, y: start.y + dy),
                end: CGPoint(x: end.x + dx, y: end.y + dy)
            )
        case .rectangle(let rect, let filled):
            copy.kind = .rectangle(rect: rect.offsetBy(dx: dx, dy: dy), filled: filled)
        case .ellipse(let rect, let filled):
            copy.kind = .ellipse(rect: rect.offsetBy(dx: dx, dy: dy), filled: filled)
        case .text(let origin, let text, let fontSize):
            copy.kind = .text(origin: CGPoint(x: origin.x + dx, y: origin.y + dy), text: text, fontSize: fontSize)
        case .pixelate(let rect, let blockSize):
            copy.kind = .pixelate(rect: rect.offsetBy(dx: dx, dy: dy), blockSize: blockSize)
        case .stepBadge(let center, let number, let radius):
            copy.kind = .stepBadge(center: CGPoint(x: center.x + dx, y: center.y + dy), number: number, radius: radius)
        }
        return copy
    }

    public static func distanceFromPoint(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let lenSq = abx * abx + aby * aby
        if lenSq < 0.0001 {
            return hypot(p.x - a.x, p.y - a.y)
        }
        let t = max(0, min(1, ((p.x - a.x) * abx + (p.y - a.y) * aby) / lenSq))
        let proj = CGPoint(x: a.x + t * abx, y: a.y + t * aby)
        return hypot(p.x - proj.x, p.y - proj.y)
    }
}

public struct AnnotationHistory: Sendable {
    public private(set) var items: [Annotation] = []
    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []

    public init(items: [Annotation] = []) {
        self.items = items
    }

    // Value semantics keep items and both history stacks together, with copy-on-write storage.
    public func snapshot() -> Self { self }
    public mutating func restore(_ snapshot: Self) { self = snapshot }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public var nextStepNumber: Int {
        let existing = items.compactMap { item -> Int? in
            if case .stepBadge(_, let num, _) = item.kind { return num }
            return nil
        }
        return (existing.max() ?? 0) + 1
    }

    public mutating func commit(_ transform: (inout [Annotation]) -> Void) {
        undoStack.append(items)
        redoStack.removeAll()
        transform(&items)
    }

    public mutating func pushSnapshot(_ snapshot: [Annotation]) {
        undoStack.append(snapshot)
        redoStack.removeAll()
    }

    public mutating func replaceLive(_ newItems: [Annotation]) {
        items = newItems
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(items)
        items = previous
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(items)
        items = next
        return true
    }

    public mutating func clear() {
        guard !items.isEmpty else { return }
        commit { $0.removeAll() }
    }
}
