import CoreGraphics
import Foundation
import Vision

// Smart geometry for the SnapShot canvas. Every point and rect here uses the canvas
// convention: flipped, top-left origin logical coordinates inside `logicalBounds`.

// MARK: - Small vector helpers

private extension CGPoint {
    static func - (lhs: CGPoint, rhs: CGPoint) -> CGPoint { CGPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y) }
    static func + (lhs: CGPoint, rhs: CGPoint) -> CGPoint { CGPoint(x: lhs.x + rhs.x, y: lhs.y + rhs.y) }
    static func * (lhs: CGPoint, rhs: CGFloat) -> CGPoint { CGPoint(x: lhs.x * rhs, y: lhs.y * rhs) }

    var length: CGFloat { hypot(x, y) }

    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }

    func dot(_ other: CGPoint) -> CGFloat { x * other.x + y * other.y }

    func cross(_ other: CGPoint) -> CGFloat { x * other.y - y * other.x }
}

private enum StrokeMetrics {
    static func pathLength(_ points: [CGPoint]) -> CGFloat {
        guard points.count >= 2 else { return 0 }
        var total: CGFloat = 0
        for idx in 1..<points.count {
            total += points[idx - 1].distance(to: points[idx])
        }
        return total
    }

    static func boundingBox(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .null }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for pt in points {
            minX = min(minX, pt.x)
            maxX = max(maxX, pt.x)
            minY = min(minY, pt.y)
            maxY = max(maxY, pt.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Largest distance from any point to the segment `a`–`b`.
    static func maxDeviation(_ points: [CGPoint], from a: CGPoint, to b: CGPoint) -> CGFloat {
        points.reduce(0) { max($0, Annotation.distanceFromPoint($1, toSegment: a, b)) }
    }

    /// Absolute shoelace area of the closed polygon through `points`.
    static func polygonArea(_ points: [CGPoint]) -> CGFloat {
        guard points.count >= 3 else { return 0 }
        var sum: CGFloat = 0
        for idx in 0..<points.count {
            let p = points[idx]
            let q = points[(idx + 1) % points.count]
            sum += p.x * q.y - q.x * p.y
        }
        return abs(sum) / 2
    }

    /// Signed angle swept around `center` while walking the stroke (radians).
    static func winding(_ points: [CGPoint], around center: CGPoint) -> CGFloat {
        guard points.count >= 2 else { return 0 }
        var total: CGFloat = 0
        var previous = atan2(points[0].y - center.y, points[0].x - center.x)
        for pt in points.dropFirst() {
            let angle = atan2(pt.y - center.y, pt.x - center.x)
            var delta = angle - previous
            while delta > .pi { delta -= 2 * .pi }
            while delta < -.pi { delta += 2 * .pi }
            total += delta
            previous = angle
        }
        return total
    }

    /// Deviation from going straight at `current`, in degrees (0 = straight, 180 = reversal).
    static func turnDegrees(_ previous: CGPoint, _ current: CGPoint, _ next: CGPoint) -> CGFloat {
        let a = current - previous
        let b = next - current
        let la = a.length
        let lb = b.length
        guard la > 0.0001, lb > 0.0001 else { return 0 }
        let cosine = max(-1, min(1, a.dot(b) / (la * lb)))
        return acos(cosine) * 180 / .pi
    }

    /// Drops consecutive points closer than `minDistance`, always keeping the exact last point.
    static func deduplicated(_ points: [CGPoint], minDistance: CGFloat) -> [CGPoint] {
        guard points.count >= 2 else { return points }
        var out: [CGPoint] = [points[0]]
        for pt in points.dropFirst() where pt.distance(to: out[out.count - 1]) >= minDistance {
            out.append(pt)
        }
        let last = points[points.count - 1]
        if out[out.count - 1] != last {
            if out.count >= 2 {
                out[out.count - 1] = last
            } else {
                out.append(last)
            }
        }
        return out
    }

    static func median(_ values: [CGFloat]) -> CGFloat? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }
}

// MARK: - 1. Freehand ink smoothing

public enum SnapshotInkSmoother {
    /// A vertex that turns more than this (degrees) is kept as a sharp corner, never rounded.
    public static let sharpCornerDegrees: CGFloat = 70

    /// Ramer-Douglas-Peucker simplification. Keeps the first and last points; returns the
    /// input unchanged when it has fewer than 3 points or `epsilon` is not positive.
    public static func simplifyRDP(_ points: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
        guard points.count >= 3, epsilon > 0 else { return points }
        let lastIndex = points.count - 1
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[lastIndex] = true

        var stack: [(start: Int, end: Int)] = [(0, lastIndex)]
        while let span = stack.popLast() {
            guard span.end > span.start + 1 else { continue }
            var farthestDistance: CGFloat = -1
            var farthestIndex = span.start
            for idx in (span.start + 1)..<span.end {
                let distance = Annotation.distanceFromPoint(points[idx], toSegment: points[span.start], points[span.end])
                if distance > farthestDistance {
                    farthestDistance = distance
                    farthestIndex = idx
                }
            }
            if farthestDistance > epsilon {
                keep[farthestIndex] = true
                stack.append((span.start, farthestIndex))
                stack.append((farthestIndex, span.end))
            }
        }

        var out: [CGPoint] = []
        out.reserveCapacity(points.count)
        for (idx, pt) in points.enumerated() where keep[idx] {
            out.append(pt)
        }
        return out
    }

    /// Cardinal (Catmull-Rom at `tension` 0.5) spline through every input point.
    /// Passes exactly through each control point, including the first and last.
    public static func smoothCatmullRom(
        _ points: [CGPoint],
        samplesPerSegment: Int = 6,
        tension: CGFloat = 0.5
    ) -> [CGPoint] {
        guard points.count >= 3 else { return points }
        let samples = max(1, samplesPerSegment)
        let lastIndex = points.count - 1
        var out: [CGPoint] = [points[0]]
        out.reserveCapacity(lastIndex * samples + 1)

        for idx in 0..<lastIndex {
            let p0 = points[max(idx - 1, 0)]
            let p1 = points[idx]
            let p2 = points[idx + 1]
            let p3 = points[min(idx + 2, lastIndex)]
            let m1 = (p2 - p0) * tension
            let m2 = (p3 - p1) * tension

            for step in 1..<samples {
                let t = CGFloat(step) / CGFloat(samples)
                let t2 = t * t
                let t3 = t2 * t
                let h00 = 2 * t3 - 3 * t2 + 1
                let h10 = t3 - 2 * t2 + t
                let h01 = -2 * t3 + 3 * t2
                let h11 = t3 - t2
                out.append(p1 * h00 + m1 * h10 + p2 * h01 + m2 * h11)
            }
            out.append(p2)
        }
        return out
    }

    /// Removes hand jitter while keeping intentional sharp turns: deduplicate, simplify with
    /// RDP, split at sharp corners, then run a Catmull-Rom spline through each run.
    public static func smoothFreehand(_ points: [CGPoint], epsilon: CGFloat = 1.8) -> [CGPoint] {
        let clean = StrokeMetrics.deduplicated(points, minDistance: 0.5)
        guard clean.count >= 3 else { return clean }
        let simplified = simplifyRDP(clean, epsilon: epsilon)
        guard simplified.count >= 3 else { return simplified }

        var runs: [[CGPoint]] = []
        var current: [CGPoint] = [simplified[0]]
        for idx in 1..<(simplified.count - 1) {
            current.append(simplified[idx])
            let turn = StrokeMetrics.turnDegrees(simplified[idx - 1], simplified[idx], simplified[idx + 1])
            if turn >= sharpCornerDegrees {
                runs.append(current)
                current = [simplified[idx]]
            }
        }
        current.append(simplified[simplified.count - 1])
        runs.append(current)

        var out: [CGPoint] = []
        for run in runs {
            let smoothed = smoothCatmullRom(run)
            if out.isEmpty {
                out = smoothed
            } else {
                out.append(contentsOf: smoothed.dropFirst())
            }
        }
        return out
    }

    /// Midpoint quadratic Bézier path, the same curve `AnnotationRenderer` strokes for ink.
    public static func buildSmoothCGPath(from points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        switch points.count {
        case 1:
            path.addLine(to: first)
        case 2:
            path.addLine(to: points[1])
        default:
            for idx in 1..<(points.count - 1) {
                let mid = CGPoint(
                    x: (points[idx].x + points[idx + 1].x) / 2,
                    y: (points[idx].y + points[idx + 1].y) / 2
                )
                path.addQuadCurve(to: mid, control: points[idx])
            }
            path.addLine(to: points[points.count - 1])
        }
        return path
    }
}

// MARK: - 2. Hold-to-snap shape recognition

public enum RecognizedShape: Equatable, Sendable {
    case line(start: CGPoint, end: CGPoint)
    case arrow(start: CGPoint, end: CGPoint)
    case rectangle(rect: CGRect)
    case ellipse(rect: CGRect)

    /// The annotation this shape becomes on the canvas.
    public func annotationKind(filled: Bool = false) -> AnnotationKind {
        switch self {
        case .line(let start, let end): return .line(start: start, end: end)
        case .arrow(let start, let end): return .arrow(start: start, end: end)
        case .rectangle(let rect): return .rectangle(rect: rect, filled: filled)
        case .ellipse(let rect): return .ellipse(rect: rect, filled: filled)
        }
    }
}

public enum SnapshotShapeRecognizer {
    /// Shapes smaller than this (longest side, points) are left as ink.
    public static let minimumShapeSize: CGFloat = 20
    /// A near-circle whose width/height ratio lies within 1 ± this becomes an exact circle.
    public static let circleAspectTolerance: CGFloat = 0.14

    /// Turns a held freehand stroke into a clean shape, or returns nil when the stroke is a
    /// genuine freeform mark (scribble, signature, checkmark) that must stay as ink.
    public static func recognize(from rawPoints: [CGPoint], snapAngles: Bool = true) -> RecognizedShape? {
        let points = StrokeMetrics.deduplicated(rawPoints, minDistance: 0.5)
        guard points.count >= 2 else { return nil }
        let box = StrokeMetrics.boundingBox(points)
        let size = max(box.width, box.height)
        guard size >= minimumShapeSize else { return nil }

        let length = StrokeMetrics.pathLength(points)
        let start = points[0]
        let end = points[points.count - 1]
        let gap = start.distance(to: end)

        let looksClosed = gap <= max(14, size * 0.22) && length >= size * 1.8
        if looksClosed {
            return recognizeClosed(points, box: box)
        }

        // Lengths for straightness are measured on a de-jittered copy so hand tremor does
        // not read as curvature.
        let calm = SnapshotInkSmoother.simplifyRDP(points, epsilon: max(2, size * 0.015))
        if let line = recognizeLine(points, calmLength: StrokeMetrics.pathLength(calm)) {
            let snappedEnd = snapAngles ? snapAngle(from: line.start, to: line.end) : line.end
            return .line(start: line.start, end: snappedEnd)
        }
        if let arrow = recognizeArrow(points) {
            let snappedEnd = snapAngles ? snapAngle(from: arrow.start, to: arrow.end) : arrow.end
            return .arrow(start: arrow.start, end: snappedEnd)
        }
        return nil
    }

    /// Rotates `end` around `start` onto the nearest multiple of 45° when the drawn angle is
    /// within `thresholdDegrees` of it, keeping the length. Otherwise returns `end` unchanged.
    public static func snapAngle(from start: CGPoint, to end: CGPoint, thresholdDegrees: CGFloat = 7.0) -> CGPoint {
        let delta = end - start
        let length = delta.length
        guard length > 0.0001 else { return end }
        let degrees = atan2(delta.y, delta.x) * 180 / .pi
        let snappedDegrees = (degrees / 45).rounded() * 45
        guard abs(degrees - snappedDegrees) <= thresholdDegrees else { return end }
        let radians = snappedDegrees * .pi / 180
        var x = start.x + cos(radians) * length
        var y = start.y + sin(radians) * length
        // Kill floating-point dust so snapped lines are exactly axis-aligned or diagonal.
        let rem = Int(snappedDegrees.rounded()) % 180
        if rem == 0 { y = start.y }
        if abs(rem) == 90 { x = start.x }
        if abs(rem) == 45 || abs(rem) == 135 {
            let side = length / 2.squareRoot()
            x = start.x + (cos(radians) >= 0 ? side : -side)
            y = start.y + (sin(radians) >= 0 ? side : -side)
        }
        return CGPoint(x: x, y: y)
    }

    // MARK: Open strokes

    private static func recognizeLine(_ points: [CGPoint], calmLength length: CGFloat) -> (start: CGPoint, end: CGPoint)? {
        let start = points[0]
        let end = points[points.count - 1]
        let chord = start.distance(to: end)
        guard chord >= minimumShapeSize, length > 0 else { return nil }
        guard chord / length >= 0.94 else { return nil }
        guard StrokeMetrics.maxDeviation(points, from: start, to: end) <= max(4, chord * 0.06) else { return nil }
        return (start, end)
    }

    /// A straight shaft from the first point to the tip (the point farthest from the start),
    /// followed by a short chevron or hook that bends back behind the tip.
    private static func recognizeArrow(_ points: [CGPoint]) -> (start: CGPoint, end: CGPoint)? {
        let start = points[0]
        var tipIndex = 0
        var tipDistance: CGFloat = 0
        for (idx, pt) in points.enumerated() {
            let distance = start.distance(to: pt)
            if distance > tipDistance {
                tipDistance = distance
                tipIndex = idx
            }
        }
        guard tipIndex >= 1, tipIndex < points.count - 1, tipDistance >= 30 else { return nil }
        let tip = points[tipIndex]
        let shaft = Array(points[0...tipIndex])
        let head = Array(points[tipIndex...])

        guard StrokeMetrics.maxDeviation(shaft, from: start, to: tip) <= max(4, tipDistance * 0.07) else { return nil }
        let calmShaft = SnapshotInkSmoother.simplifyRDP(shaft, epsilon: max(2, tipDistance * 0.015))
        guard StrokeMetrics.pathLength(calmShaft) <= tipDistance * 1.12 else { return nil }

        let headLength = StrokeMetrics.pathLength(head)
        guard headLength >= max(6, tipDistance * 0.08) else { return nil }

        let direction = (tip - start) * (1 / tipDistance)
        let reach = tipDistance * 0.5
        let overshootAllowance = max(4, tipDistance * 0.05)
        var widestWing: (back: CGFloat, side: CGFloat)?
        for pt in head {
            let offset = pt - tip
            guard offset.length <= reach else { return nil }
            let back = -offset.dot(direction)
            guard back >= -overshootAllowance else { return nil }
            let side = abs(direction.cross(offset))
            if widestWing == nil || side > widestWing!.side {
                widestWing = (back, side)
            }
        }
        guard let wing = widestWing, wing.side >= max(4, tipDistance * 0.05), wing.back > 0 else { return nil }
        let wingDegrees = atan2(wing.side, wing.back) * 180 / .pi
        guard wingDegrees >= 12, wingDegrees <= 78 else { return nil }
        return (start, tip)
    }

    // MARK: Closed strokes

    private static func recognizeClosed(_ points: [CGPoint], box: CGRect) -> RecognizedShape? {
        let minSide = min(box.width, box.height)
        guard minSide >= 10 else { return nil }
        let center = CGPoint(x: box.midX, y: box.midY)
        guard abs(StrokeMetrics.winding(points, around: center)) >= 1.6 * .pi else { return nil }

        let fill = StrokeMetrics.polygonArea(points) / (box.width * box.height)
        let ellipseError = ellipseFitError(points, box: box)
        let rectangleError = rectangleFitError(points, box: box)

        let ellipseFits = ellipseError <= 0.1 && fill >= 0.66 && fill <= 0.9
        let rectangleFits = rectangleError.mean <= 0.075 && rectangleError.cornersCovered && fill >= 0.84

        if rectangleFits && (!ellipseFits || rectangleError.mean < ellipseError) {
            return .rectangle(rect: robustRectangle(points, box: box))
        }
        if ellipseFits {
            var rect = box
            let aspect = box.width / box.height
            if abs(aspect - 1) <= circleAspectTolerance {
                let diameter = (box.width + box.height) / 2
                rect = CGRect(x: box.midX - diameter / 2, y: box.midY - diameter / 2, width: diameter, height: diameter)
            }
            return .ellipse(rect: rect)
        }
        return nil
    }

    /// Mean |r − 1| where r is each point's radius in the box's normalized ellipse space.
    private static func ellipseFitError(_ points: [CGPoint], box: CGRect) -> CGFloat {
        let rx = box.width / 2
        let ry = box.height / 2
        guard rx > 0, ry > 0 else { return .infinity }
        let total = points.reduce(CGFloat(0)) { sum, pt in
            let r = hypot((pt.x - box.midX) / rx, (pt.y - box.midY) / ry)
            return sum + abs(r - 1)
        }
        return total / CGFloat(points.count)
    }

    /// Mean distance to the nearest box edge (relative to the shorter side), and whether
    /// every corner of the box has stroke ink close to it.
    private static func rectangleFitError(_ points: [CGPoint], box: CGRect) -> (mean: CGFloat, cornersCovered: Bool) {
        let minSide = min(box.width, box.height)
        guard minSide > 0 else { return (.infinity, false) }
        let total = points.reduce(CGFloat(0)) { sum, pt in
            sum + min(pt.x - box.minX, box.maxX - pt.x, pt.y - box.minY, box.maxY - pt.y)
        }
        let corners = [
            CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
            CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)
        ]
        let reach = minSide * 0.15
        let covered = corners.allSatisfy { corner in
            points.contains { $0.distance(to: corner) <= reach }
        }
        return (total / CGFloat(points.count) / minSide, covered)
    }

    /// Each side is the median of the points nearest to it, so corner overshoot and a
    /// crossing at the closure do not inflate the rectangle.
    private static func robustRectangle(_ points: [CGPoint], box: CGRect) -> CGRect {
        var left: [CGFloat] = [], right: [CGFloat] = [], top: [CGFloat] = [], bottom: [CGFloat] = []
        for pt in points {
            let distances = [pt.x - box.minX, box.maxX - pt.x, pt.y - box.minY, box.maxY - pt.y]
            let nearest = distances.enumerated().min { $0.element < $1.element }?.offset ?? 0
            switch nearest {
            case 0: left.append(pt.x)
            case 1: right.append(pt.x)
            case 2: top.append(pt.y)
            default: bottom.append(pt.y)
            }
        }
        let minX = StrokeMetrics.median(left) ?? box.minX
        let maxX = StrokeMetrics.median(right) ?? box.maxX
        let minY = StrokeMetrics.median(top) ?? box.minY
        let maxY = StrokeMetrics.median(bottom) ?? box.maxY
        guard maxX - minX >= 1, maxY - minY >= 1 else { return box }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

// MARK: - 3. Vision magnetic guides

public struct VisionUIElement: Equatable, Sendable {
    public enum ElementKind: String, Equatable, Sendable {
        case rectangle
        case textLine
    }

    public let rect: CGRect
    public let kind: ElementKind
    public let text: String?

    public init(rect: CGRect, kind: ElementKind, text: String? = nil) {
        self.rect = rect.standardized
        self.kind = kind
        self.text = text
    }
}

public struct SnapGuideLine: Equatable, Sendable {
    public enum Axis: Sendable {
        case vertical
        case horizontal
    }

    public let axis: Axis
    /// x for a vertical guide, y for a horizontal one.
    public let position: CGFloat
    public let spanStart: CGFloat
    public let spanEnd: CGFloat

    public init(axis: Axis, position: CGFloat, spanStart: CGFloat, spanEnd: CGFloat) {
        self.axis = axis
        self.position = position
        self.spanStart = min(spanStart, spanEnd)
        self.spanEnd = max(spanStart, spanEnd)
    }
}

public struct RectSnapResult: Equatable, Sendable {
    public let rect: CGRect
    public let guides: [SnapGuideLine]
    public let snappedElement: VisionUIElement?

    public init(rect: CGRect, guides: [SnapGuideLine], snappedElement: VisionUIElement?) {
        self.rect = rect
        self.guides = guides
        self.snappedElement = snappedElement
    }
}

public struct PointSnapResult: Equatable, Sendable {
    public let point: CGPoint
    public let guides: [SnapGuideLine]
    public let snappedElement: VisionUIElement?

    public init(point: CGPoint, guides: [SnapGuideLine], snappedElement: VisionUIElement?) {
        self.point = point
        self.guides = guides
        self.snappedElement = snappedElement
    }
}

public struct AutoFrameResult: Equatable, Sendable {
    public let rect: CGRect
    public let matchedElements: Int
    public let paddingApplied: CGFloat

    public init(rect: CGRect, matchedElements: Int, paddingApplied: CGFloat) {
        self.rect = rect
        self.matchedElements = matchedElements
        self.paddingApplied = paddingApplied
    }
}

/// UI rectangles and text lines found by Vision in a capture, in logical canvas coordinates,
/// plus the snapping queries the canvas runs against them while the user draws.
public struct SnapshotVisionGuideMap: Equatable, Sendable {
    public let logicalBounds: CGRect
    public let elements: [VisionUIElement]

    public init(elements: [VisionUIElement], logicalBounds: CGRect) {
        self.logicalBounds = logicalBounds.standardized
        self.elements = elements
    }

    public static func empty(logicalBounds: CGRect) -> SnapshotVisionGuideMap {
        SnapshotVisionGuideMap(elements: [], logicalBounds: logicalBounds)
    }

    // MARK: Analysis

    /// Runs rectangle detection and fast text recognition off the main thread. `cgImage`
    /// must cover `logicalBounds`; with `selectionRect` only that part of the image is read.
    public static func analyze(
        cgImage: CGImage,
        logicalBounds: CGRect,
        selectionRect: CGRect? = nil
    ) async -> SnapshotVisionGuideMap {
        await Task.detached(priority: .userInitiated) {
            analyzeNow(cgImage: cgImage, logicalBounds: logicalBounds, selectionRect: selectionRect)
        }.value
    }

    static func analyzeNow(cgImage: CGImage, logicalBounds: CGRect, selectionRect: CGRect?) -> SnapshotVisionGuideMap {
        let bounds = logicalBounds.standardized
        guard bounds.width > 0, bounds.height > 0, cgImage.width > 0, cgImage.height > 0 else {
            return .empty(logicalBounds: bounds)
        }

        var image = cgImage
        var region = bounds
        if let selection = selectionRect?.standardized.intersection(bounds),
           !selection.isNull, selection.width >= 4, selection.height >= 4 {
            let scaleX = CGFloat(cgImage.width) / bounds.width
            let scaleY = CGFloat(cgImage.height) / bounds.height
            let pixelRect = CGRect(
                x: (selection.minX - bounds.minX) * scaleX,
                y: (selection.minY - bounds.minY) * scaleY,
                width: selection.width * scaleX,
                height: selection.height * scaleY
            )
            .integral
            .intersection(CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
            // CGImage cropping counts rows from the top, matching the logical convention.
            if !pixelRect.isNull, pixelRect.width >= 1, pixelRect.height >= 1,
               let cropped = cgImage.cropping(to: pixelRect) {
                image = cropped
                region = CGRect(
                    x: bounds.minX + pixelRect.minX / scaleX,
                    y: bounds.minY + pixelRect.minY / scaleY,
                    width: pixelRect.width / scaleX,
                    height: pixelRect.height / scaleY
                )
            }
        }

        let rectangles = VNDetectRectanglesRequest()
        rectangles.maximumObservations = 24
        rectangles.minimumAspectRatio = 0.05
        rectangles.maximumAspectRatio = 1.0
        rectangles.minimumSize = 0.05
        rectangles.minimumConfidence = 0.5
        rectangles.quadratureTolerance = 20

        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .fast
        text.usesLanguageCorrection = false

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        // Separate performs so a failure in one detector still keeps the other's results.
        try? handler.perform([rectangles])
        try? handler.perform([text])

        var found: [VisionUIElement] = []
        for observation in rectangles.results ?? [] {
            found.append(VisionUIElement(
                rect: logicalRect(fromVisionNormalized: observation.boundingBox, in: region),
                kind: .rectangle
            ))
        }
        for observation in text.results ?? [] {
            let string = observation.topCandidates(1).first?.string
            found.append(VisionUIElement(
                rect: logicalRect(fromVisionNormalized: observation.boundingBox, in: region),
                kind: .textLine,
                text: string
            ))
        }
        return SnapshotVisionGuideMap(elements: normalized(found, region: region), logicalBounds: bounds)
    }

    /// Converts a Vision bounding box (normalized 0…1, bottom-left origin) into the top-left
    /// logical rect it covers inside `region`.
    public static func logicalRect(fromVisionNormalized normalized: CGRect, in region: CGRect) -> CGRect {
        let n = normalized.standardized
        return CGRect(
            x: region.minX + n.minX * region.width,
            y: region.minY + (1 - n.maxY) * region.height,
            width: n.width * region.width,
            height: n.height * region.height
        )
    }

    /// Drops slivers, the image's own border and duplicates, then sorts top-to-bottom,
    /// left-to-right so every query is deterministic.
    static func normalized(_ elements: [VisionUIElement], region: CGRect) -> [VisionUIElement] {
        let regionArea = region.width * region.height
        var kept: [VisionUIElement] = []
        for element in elements {
            let r = element.rect
            guard r.width >= 2, r.height >= 2 else { continue }
            if element.kind == .rectangle, regionArea > 0, r.width * r.height >= regionArea * 0.96 { continue }
            let duplicate = kept.contains { $0.kind == element.kind && intersectionOverUnion($0.rect, r) >= 0.85 }
            if !duplicate { kept.append(element) }
        }
        return kept.sorted { a, b in
            if a.rect.minY != b.rect.minY { return a.rect.minY < b.rect.minY }
            if a.rect.minX != b.rect.minX { return a.rect.minX < b.rect.minX }
            return a.kind.rawValue < b.kind.rawValue
        }
    }

    static func intersectionOverUnion(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let overlap = a.intersection(b)
        guard !overlap.isNull else { return 0 }
        let inter = overlap.width * overlap.height
        let union = a.width * a.height + b.width * b.height - inter
        return union > 0 ? inter / union : 0
    }

    // MARK: Rect snapping

    /// Snaps a drawn or moved rect to the detected UI. A rect whose four edges are all within
    /// `threshold` of one element locks onto it; otherwise each edge snaps on its own, and a
    /// rect with no edge snap may still align its center with an element center.
    public func snapRect(_ rect: CGRect, threshold: CGFloat = 8.0) -> RectSnapResult {
        let r = rect.standardized
        guard threshold > 0, !elements.isEmpty else {
            return RectSnapResult(rect: r, guides: [], snappedElement: nil)
        }

        var lock: (element: VisionUIElement, cost: CGFloat)?
        for element in elements {
            let e = element.rect
            let deltas = [abs(r.minX - e.minX), abs(r.maxX - e.maxX), abs(r.minY - e.minY), abs(r.maxY - e.maxY)]
            guard (deltas.max() ?? .infinity) <= threshold else { continue }
            let cost = deltas.reduce(0, +)
            if lock == nil || cost < lock!.cost {
                lock = (element, cost)
            }
        }
        if let lock {
            let e = lock.element.rect
            let guides = [
                SnapGuideLine(axis: .vertical, position: e.minX, spanStart: min(e.minY, r.minY), spanEnd: max(e.maxY, r.maxY)),
                SnapGuideLine(axis: .vertical, position: e.maxX, spanStart: min(e.minY, r.minY), spanEnd: max(e.maxY, r.maxY)),
                SnapGuideLine(axis: .horizontal, position: e.minY, spanStart: min(e.minX, r.minX), spanEnd: max(e.maxX, r.maxX)),
                SnapGuideLine(axis: .horizontal, position: e.maxY, spanStart: min(e.minX, r.minX), spanEnd: max(e.maxX, r.maxX))
            ]
            return RectSnapResult(rect: e, guides: guides, snappedElement: lock.element)
        }

        let horizontal = snapAxis(lo: r.minX, hi: r.maxX, threshold: threshold, edges: { ($0.minX, $0.midX, $0.maxX) })
        let vertical = snapAxis(lo: r.minY, hi: r.maxY, threshold: threshold, edges: { ($0.minY, $0.midY, $0.maxY) })
        let snapped = CGRect(
            x: horizontal.lo,
            y: vertical.lo,
            width: horizontal.hi - horizontal.lo,
            height: vertical.hi - vertical.lo
        )

        var guides: [SnapGuideLine] = []
        for hit in horizontal.hits {
            let e = hit.element.rect
            guides.append(SnapGuideLine(axis: .vertical, position: hit.position, spanStart: min(e.minY, snapped.minY), spanEnd: max(e.maxY, snapped.maxY)))
        }
        for hit in vertical.hits {
            let e = hit.element.rect
            guides.append(SnapGuideLine(axis: .horizontal, position: hit.position, spanStart: min(e.minX, snapped.minX), spanEnd: max(e.maxX, snapped.maxX)))
        }
        let closest = (horizontal.hits + vertical.hits).min { $0.delta < $1.delta }?.element
        return RectSnapResult(rect: snapped, guides: guides, snappedElement: closest)
    }

    private struct AxisHit {
        let position: CGFloat
        let delta: CGFloat
        let element: VisionUIElement
    }

    private func snapAxis(
        lo: CGFloat,
        hi: CGFloat,
        threshold: CGFloat,
        edges: (CGRect) -> (min: CGFloat, mid: CGFloat, max: CGFloat)
    ) -> (lo: CGFloat, hi: CGFloat, hits: [AxisHit]) {
        func nearest(to value: CGFloat, using pick: ((min: CGFloat, mid: CGFloat, max: CGFloat)) -> [CGFloat]) -> AxisHit? {
            var best: AxisHit?
            for element in elements {
                for target in pick(edges(element.rect)) {
                    let delta = abs(value - target)
                    if delta <= threshold, best == nil || delta < best!.delta {
                        best = AxisHit(position: target, delta: delta, element: element)
                    }
                }
            }
            return best
        }

        let allEdges: ((min: CGFloat, mid: CGFloat, max: CGFloat)) -> [CGFloat] = { [$0.min, $0.mid, $0.max] }
        let loHit = nearest(to: lo, using: allEdges)
        var hiHit = nearest(to: hi, using: allEdges)
        let newLo = loHit?.position ?? lo
        var newHi = hiHit?.position ?? hi
        if newHi - newLo < 1 {
            hiHit = nil
            newHi = hi
        }
        if loHit != nil || hiHit != nil {
            return (newLo, newHi, [loHit, hiHit].compactMap { $0 })
        }

        let mid = (lo + hi) / 2
        if let midHit = nearest(to: mid, using: { [$0.mid] }) {
            let shift = midHit.position - mid
            return (lo + shift, hi + shift, [midHit])
        }
        return (lo, hi, [])
    }

    // MARK: Point snapping

    public func snapArrowTip(from start: CGPoint, to end: CGPoint) -> PointSnapResult {
        snapPoint(end, threshold: min(12, start.distance(to: end) * 0.22), includeCenter: false)
    }

    /// Step badges and lines may use the center. Arrows leave the label uncovered.
    public func snapPoint(_ point: CGPoint, threshold: CGFloat = 8.0, includeCenter: Bool = true) -> PointSnapResult {
        guard threshold > 0 else { return PointSnapResult(point: point, guides: [], snappedElement: nil) }
        var best: (anchor: CGPoint, distance: CGFloat, element: VisionUIElement)?
        for element in elements {
            let e = element.rect
            let anchors = [
                CGPoint(x: e.midX, y: e.midY),
                CGPoint(x: e.midX, y: e.minY),
                CGPoint(x: e.maxX, y: e.midY),
                CGPoint(x: e.midX, y: e.maxY),
                CGPoint(x: e.minX, y: e.midY)
            ]
            for anchor in anchors.dropFirst(includeCenter ? 0 : 1) {
                let distance = anchor.distance(to: point)
                if distance <= threshold, best == nil || distance < best!.distance {
                    best = (anchor, distance, element)
                }
            }
        }
        guard let best else { return PointSnapResult(point: point, guides: [], snappedElement: nil) }
        let e = best.element.rect
        let guides = [
            SnapGuideLine(axis: .vertical, position: best.anchor.x, spanStart: e.minY, spanEnd: e.maxY),
            SnapGuideLine(axis: .horizontal, position: best.anchor.y, spanStart: e.minX, spanEnd: e.maxX)
        ]
        return PointSnapResult(point: best.anchor, guides: guides, snappedElement: best.element)
    }

    // MARK: Highlighter lock

    /// When a highlighter stroke runs along a detected text line, replaces it with a straight
    /// stroke on the line's vertical center. Ends close to the line's edges snap to them, and a
    /// stroke covering most of the line takes the full line width. Drawing direction is kept.
    public func lockHighlighterStroke(
        _ points: [CGPoint],
        threshold: CGFloat = 14.0
    ) -> (points: [CGPoint], lockedLine: VisionUIElement?) {
        guard points.count >= 2, let first = points.first, let last = points.last else { return (points, nil) }
        let box = StrokeMetrics.boundingBox(points)
        guard box.width >= 6 else { return (points, nil) }
        let meanY = points.reduce(CGFloat(0)) { $0 + $1.y } / CGFloat(points.count)

        var best: (element: VisionUIElement, offset: CGFloat)?
        for element in elements where element.kind == .textLine {
            let line = element.rect
            let offset = abs(meanY - line.midY)
            guard offset <= max(threshold, line.height / 2) else { continue }
            guard box.height <= max(threshold * 2, line.height * 1.5) else { continue }
            let overlap = min(box.maxX, line.maxX) - max(box.minX, line.minX)
            guard overlap >= box.width * 0.5 else { continue }
            if best == nil || offset < best!.offset {
                best = (element, offset)
            }
        }
        guard let line = best?.element.rect else { return (points, nil) }

        var startX = max(line.minX, box.minX)
        var endX = min(line.maxX, box.maxX)
        if (endX - startX) >= line.width * 0.7 {
            startX = line.minX
            endX = line.maxX
        } else {
            if startX - line.minX <= threshold { startX = line.minX }
            if line.maxX - endX <= threshold { endX = line.maxX }
        }
        let y = line.midY
        let leftToRight = last.x >= first.x
        let locked = leftToRight
            ? [CGPoint(x: startX, y: y), CGPoint(x: endX, y: y)]
            : [CGPoint(x: endX, y: y), CGPoint(x: startX, y: y)]
        return (locked, best?.element)
    }

    // MARK: 2e. Smart auto-framing

    /// Finds the dominant UI card inside `currentSelection` (or, failing that, the cluster of
    /// UI elements in it) and returns a selection with the same `padding` on every side.
    /// Padding shrinks evenly when the frame would cross `logicalBounds`.
    public func smartAutoFrame(
        currentSelection: CGRect,
        logicalBounds: CGRect,
        padding: CGFloat = 16.0
    ) -> AutoFrameResult? {
        let selection = currentSelection.standardized
        let bounds = logicalBounds.standardized
        let selectionArea = selection.width * selection.height
        guard selectionArea > 0, bounds.width > 0, bounds.height > 0 else { return nil }

        let inside = elements.filter { element in
            let e = element.rect
            let overlap = e.intersection(selection)
            guard !overlap.isNull, e.width > 0, e.height > 0 else { return false }
            return (overlap.width * overlap.height) / (e.width * e.height) >= 0.6
        }
        guard !inside.isEmpty else { return nil }

        var content: CGRect
        var matched: Int
        let container = inside
            .filter { $0.kind == .rectangle && $0.rect.width * $0.rect.height >= selectionArea * 0.2 }
            .max { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }
        if let container {
            content = container.rect
            matched = inside.filter { container.rect.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }.count
        } else {
            content = inside.dropFirst().reduce(inside[0].rect) { $0.union($1.rect) }
            matched = inside.count
        }

        content = content.intersection(bounds)
        guard !content.isNull, content.width > 0, content.height > 0 else { return nil }
        let room = min(
            content.minX - bounds.minX,
            bounds.maxX - content.maxX,
            content.minY - bounds.minY,
            bounds.maxY - content.maxY
        )
        let applied = max(0, min(padding, room))
        return AutoFrameResult(
            rect: content.insetBy(dx: -applied, dy: -applied),
            matchedElements: max(1, matched),
            paddingApplied: applied
        )
    }
}
