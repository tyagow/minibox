import AppKit
import CoreGraphics
import CoreText
import Foundation
@testable import SnapShotTool
import Testing

// Deterministic "hand" noise: same inputs always give the same jitter.
private func jitter(_ index: Int, amplitude: CGFloat) -> CGFloat {
    let i = CGFloat(index)
    return amplitude * (0.65 * sin(i * 1.73) + 0.35 * cos(i * 3.11))
}

private func totalTurning(_ points: [CGPoint]) -> CGFloat {
    guard points.count >= 3 else { return 0 }
    var total: CGFloat = 0
    for idx in 1..<(points.count - 1) {
        let a = CGPoint(x: points[idx].x - points[idx - 1].x, y: points[idx].y - points[idx - 1].y)
        let b = CGPoint(x: points[idx + 1].x - points[idx].x, y: points[idx + 1].y - points[idx].y)
        let la = hypot(a.x, a.y), lb = hypot(b.x, b.y)
        guard la > 0.0001, lb > 0.0001 else { continue }
        total += acos(max(-1, min(1, (a.x * b.x + a.y * b.y) / (la * lb))))
    }
    return total
}

private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

private func near(_ a: CGRect, _ b: CGRect, _ tolerance: CGFloat) -> Bool {
    abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
        && abs(a.maxX - b.maxX) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
}

/// Points along a straight segment with perpendicular jitter.
private func jitteryLine(from a: CGPoint, to b: CGPoint, steps: Int, amplitude: CGFloat = 1.2, seed: Int = 0) -> [CGPoint] {
    let dx = b.x - a.x, dy = b.y - a.y
    let len = max(hypot(dx, dy), 0.0001)
    let nx = -dy / len, ny = dx / len
    return (0...steps).map { step in
        let t = CGFloat(step) / CGFloat(steps)
        let off = (step == 0 || step == steps) ? 0 : jitter(step + seed, amplitude: amplitude)
        return CGPoint(x: a.x + dx * t + nx * off, y: a.y + dy * t + ny * off)
    }
}

private func handDrawnEllipse(center: CGPoint, rx: CGFloat, ry: CGFloat, steps: Int = 72, wobble: CGFloat = 0.03, overlap: CGFloat = 0.05) -> [CGPoint] {
    let total = 2 * CGFloat.pi * (1 + overlap)
    return (0...steps).map { step in
        let t = CGFloat(step) / CGFloat(steps) * total - .pi / 2
        let w = 1 + jitter(step, amplitude: wobble)
        return CGPoint(x: center.x + cos(t) * rx * w, y: center.y + sin(t) * ry * w)
    }
}

@Suite("Snapshot Smart Geometry — ink smoothing")
struct SnapshotInkSmootherTests {

    @Test("RDP collapses collinear points to the two endpoints")
    func rdpCollapsesCollinear() {
        let points = (0...20).map { CGPoint(x: CGFloat($0) * 5, y: 40) }
        let simplified = SnapshotInkSmoother.simplifyRDP(points, epsilon: 1)
        #expect(simplified == [CGPoint(x: 0, y: 40), CGPoint(x: 100, y: 40)])
    }

    @Test("RDP keeps real peaks and returns degenerate input unchanged")
    func rdpKeepsPeaksAndDegenerates() {
        let zigzag = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 15.1), CGPoint(x: 20, y: 30), CGPoint(x: 30, y: 15), CGPoint(x: 40, y: 0)]
        let simplified = SnapshotInkSmoother.simplifyRDP(zigzag, epsilon: 2)
        #expect(simplified.first == zigzag.first)
        #expect(simplified.last == zigzag.last)
        #expect(simplified.contains(CGPoint(x: 20, y: 30)))
        #expect(simplified == [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 30), CGPoint(x: 40, y: 0)])

        let two = [CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4)]
        #expect(SnapshotInkSmoother.simplifyRDP(two, epsilon: 2) == two)
        #expect(SnapshotInkSmoother.simplifyRDP([], epsilon: 2).isEmpty)
        #expect(SnapshotInkSmoother.simplifyRDP(zigzag, epsilon: 0) == zigzag)
    }

    @Test("Catmull-Rom passes through every control point and fills the segments")
    func catmullRomInterpolates() {
        let controls = [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 40), CGPoint(x: 100, y: 0), CGPoint(x: 150, y: 40)]
        let curve = SnapshotInkSmoother.smoothCatmullRom(controls, samplesPerSegment: 6)
        #expect(curve.count == 3 * 6 + 1)
        #expect(curve.first == controls.first)
        #expect(curve.last == controls.last)
        for (segment, control) in controls.enumerated() {
            #expect(curve[segment * 6] == control)
        }
        #expect(SnapshotInkSmoother.smoothCatmullRom(Array(controls.prefix(2))) == Array(controls.prefix(2)))
    }

    @Test("smoothFreehand removes jitter and keeps the exact start and end")
    func smoothFreehandReducesJitter() {
        let raw = jitteryLine(from: CGPoint(x: 20, y: 80), to: CGPoint(x: 320, y: 110), steps: 120, amplitude: 1.3)
        let smooth = SnapshotInkSmoother.smoothFreehand(raw)
        #expect(smooth.first == raw.first)
        #expect(smooth.last == raw.last)
        let rawTurning = totalTurning(raw)
        let smoothTurning = totalTurning(smooth)
        #expect(rawTurning > 10)
        #expect(smoothTurning < rawTurning * 0.1)
        // Stays faithful: never wanders from the drawn path.
        for pt in smooth {
            #expect(Annotation.distanceFromPoint(pt, toSegment: raw[0], raw[raw.count - 1]) <= 2.5)
        }
    }

    @Test("smoothFreehand keeps an intentional sharp corner sharp")
    func smoothFreehandKeepsCorner() {
        let corner = CGPoint(x: 200, y: 60)
        let down = jitteryLine(from: CGPoint(x: 40, y: 220), to: corner, steps: 60, amplitude: 1.0)
        let up = jitteryLine(from: corner, to: CGPoint(x: 360, y: 220), steps: 60, amplitude: 1.0, seed: 61)
        let raw = down + up.dropFirst()
        let smooth = SnapshotInkSmoother.smoothFreehand(raw)
        let closest = smooth.map { distance($0, corner) }.min() ?? .infinity
        #expect(closest <= 2.0)
        #expect(smooth.first == raw.first)
        #expect(smooth.last == raw.last)
    }

    @Test("smoothFreehand on a curve keeps it round without jitter")
    func smoothFreehandOnArc() {
        let raw = (0...90).map { step -> CGPoint in
            let t = CGFloat(step) / 90 * .pi
            let r = 100 + jitter(step, amplitude: 1.2)
            return CGPoint(x: 200 + cos(t) * r, y: 200 - sin(t) * r)
        }
        let smooth = SnapshotInkSmoother.smoothFreehand(raw)
        #expect(totalTurning(smooth) < totalTurning(raw) * 0.5)
        for pt in smooth {
            #expect(abs(distance(pt, CGPoint(x: 200, y: 200)) - 100) <= 3)
        }
    }

    @Test("buildSmoothCGPath covers the stroke and handles 1 and 2 points")
    func buildPath() {
        let points = [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 40), CGPoint(x: 110, y: 10), CGPoint(x: 160, y: 40)]
        let path = SnapshotInkSmoother.buildSmoothCGPath(from: points)
        #expect(!path.isEmpty)
        #expect(path.currentPoint == CGPoint(x: 160, y: 40))
        let box = path.boundingBoxOfPath
        #expect(box.minX >= 10 && box.maxX <= 160)
        #expect(box.minY >= 10 && box.maxY <= 40)

        let dot = SnapshotInkSmoother.buildSmoothCGPath(from: [CGPoint(x: 5, y: 5)])
        #expect(dot.currentPoint == CGPoint(x: 5, y: 5))
        let segment = SnapshotInkSmoother.buildSmoothCGPath(from: [CGPoint(x: 0, y: 0), CGPoint(x: 9, y: 9)])
        #expect(segment.currentPoint == CGPoint(x: 9, y: 9))
        #expect(SnapshotInkSmoother.buildSmoothCGPath(from: []).isEmpty)
    }
}

@Suite("Snapshot Smart Geometry — hold-to-snap shapes")
struct SnapshotShapeRecognizerTests {

    @Test("A wobbly horizontal stroke becomes an exactly horizontal line")
    func horizontalLine() throws {
        let raw = jitteryLine(from: CGPoint(x: 30, y: 100), to: CGPoint(x: 330, y: 103), steps: 80, amplitude: 1.5)
        let shape = try #require(SnapshotShapeRecognizer.recognize(from: raw))
        guard case .line(let start, let end) = shape else {
            Issue.record("Expected a line, got \(shape)")
            return
        }
        #expect(start == CGPoint(x: 30, y: 100))
        #expect(end.y == start.y)
        #expect(abs(end.x - 330) <= 1)
    }

    @Test("A 42° stroke snaps to exactly 45°, an 86° stroke to vertical")
    func diagonalAndVerticalSnap() throws {
        let len: CGFloat = 200
        let a42 = 42 * CGFloat.pi / 180
        let diag = jitteryLine(from: CGPoint(x: 50, y: 50), to: CGPoint(x: 50 + cos(a42) * len, y: 50 + sin(a42) * len), steps: 60)
        guard case .line(let s1, let e1) = try #require(SnapshotShapeRecognizer.recognize(from: diag)) else {
            Issue.record("Expected a line")
            return
        }
        #expect(abs(abs(e1.x - s1.x) - abs(e1.y - s1.y)) < 0.0001)
        #expect(abs(distance(s1, e1) - len) <= 1)

        let a86 = 86 * CGFloat.pi / 180
        let vert = jitteryLine(from: CGPoint(x: 80, y: 20), to: CGPoint(x: 80 + cos(a86) * len, y: 20 + sin(a86) * len), steps: 60)
        guard case .line(let s2, let e2) = try #require(SnapshotShapeRecognizer.recognize(from: vert)) else {
            Issue.record("Expected a line")
            return
        }
        #expect(e2.x == s2.x)
    }

    @Test("Angles outside the ±7° window stay as drawn; snapAngles false never snaps")
    func noSnapOutsideWindow() throws {
        let a30 = 30 * CGFloat.pi / 180
        let end = CGPoint(x: 40 + cos(a30) * 200, y: 40 + sin(a30) * 200)
        let raw = jitteryLine(from: CGPoint(x: 40, y: 40), to: end, steps: 50, amplitude: 0.8)
        guard case .line(_, let e) = try #require(SnapshotShapeRecognizer.recognize(from: raw)) else {
            Issue.record("Expected a line")
            return
        }
        #expect(distance(e, end) < 0.001)

        let flat = jitteryLine(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 200, y: 8), steps: 40, amplitude: 0.5)
        guard case .line(_, let e2) = try #require(SnapshotShapeRecognizer.recognize(from: flat, snapAngles: false)) else {
            Issue.record("Expected a line")
            return
        }
        #expect(e2 == CGPoint(x: 200, y: 8))
    }

    @Test("snapAngle helper snaps within threshold and keeps length")
    func snapAngleHelper() {
        let start = CGPoint(x: 10, y: 10)
        let snapped = SnapshotShapeRecognizer.snapAngle(from: start, to: CGPoint(x: 110, y: 16))
        #expect(snapped.y == 10)
        #expect(abs(snapped.x - (10 + hypot(100, 6))) < 0.0001)
        let up = SnapshotShapeRecognizer.snapAngle(from: start, to: CGPoint(x: 14, y: -90))
        #expect(up.x == 10)
        let free = CGPoint(x: 110, y: 40)
        #expect(SnapshotShapeRecognizer.snapAngle(from: start, to: free) == free)
        #expect(SnapshotShapeRecognizer.snapAngle(from: start, to: start) == start)
    }

    @Test("A hand-drawn rectangle with overshoot becomes a clean rectangle")
    func rectangle() throws {
        let corners = [CGPoint(x: 100, y: 80), CGPoint(x: 340, y: 80), CGPoint(x: 340, y: 230), CGPoint(x: 100, y: 230), CGPoint(x: 100, y: 84), CGPoint(x: 114, y: 79)]
        var raw: [CGPoint] = []
        for idx in 0..<(corners.count - 1) {
            let side = jitteryLine(from: corners[idx], to: corners[idx + 1], steps: 30, amplitude: 1.4, seed: idx * 31)
            raw.append(contentsOf: idx == 0 ? side : Array(side.dropFirst()))
        }
        let shape = try #require(SnapshotShapeRecognizer.recognize(from: raw))
        guard case .rectangle(let rect) = shape else {
            Issue.record("Expected a rectangle, got \(shape)")
            return
        }
        #expect(near(rect, CGRect(x: 100, y: 80, width: 240, height: 150), 3), "got \(rect)")
    }

    @Test("A near-circle snaps to an exact circle; a wide ellipse stays an ellipse")
    func circleAndEllipse() throws {
        let circleRaw = handDrawnEllipse(center: CGPoint(x: 200, y: 200), rx: 64, ry: 58)
        guard case .ellipse(let circle) = try #require(SnapshotShapeRecognizer.recognize(from: circleRaw)) else {
            Issue.record("Expected an ellipse")
            return
        }
        #expect(circle.width == circle.height)
        #expect(abs(circle.midX - 200) <= 4 && abs(circle.midY - 200) <= 4)
        #expect(abs(circle.width - 122) <= 10)

        let ellipseRaw = handDrawnEllipse(center: CGPoint(x: 300, y: 150), rx: 120, ry: 55, steps: 90)
        guard case .ellipse(let ellipse) = try #require(SnapshotShapeRecognizer.recognize(from: ellipseRaw)) else {
            Issue.record("Expected an ellipse")
            return
        }
        #expect(ellipse.width / ellipse.height > 1.8)
        #expect(abs(ellipse.midX - 300) <= 4 && abs(ellipse.midY - 150) <= 4)
    }

    @Test("A shaft with a chevron or a single hook becomes an arrow to the tip")
    func arrowWithHook() throws {
        let start = CGPoint(x: 40, y: 200)
        let tip = CGPoint(x: 260, y: 202)
        let shaft = jitteryLine(from: start, to: tip, steps: 60, amplitude: 1.0)
        let chevron = jitteryLine(from: tip, to: CGPoint(x: 236, y: 184), steps: 8, amplitude: 0.4)
            + jitteryLine(from: CGPoint(x: 236, y: 184), to: tip, steps: 8, amplitude: 0.4).dropFirst()
            + jitteryLine(from: tip, to: CGPoint(x: 236, y: 220), steps: 8, amplitude: 0.4).dropFirst()
        let shape = try #require(SnapshotShapeRecognizer.recognize(from: shaft + chevron.dropFirst()))
        guard case .arrow(let s, let e) = shape else {
            Issue.record("Expected an arrow, got \(shape)")
            return
        }
        #expect(s == start)
        #expect(e.y == s.y)
        #expect(abs(e.x - 260) <= 1)

        let hookShaft = jitteryLine(from: CGPoint(x: 50, y: 50), to: CGPoint(x: 200, y: 200), steps: 50)
        let hook = jitteryLine(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 198, y: 176), steps: 6, amplitude: 0.3)
        guard case .arrow(_, let e2) = try #require(SnapshotShapeRecognizer.recognize(from: hookShaft + hook.dropFirst())) else {
            Issue.record("Expected an arrow")
            return
        }
        #expect(distance(e2, CGPoint(x: 200, y: 200)) < 0.0001)
    }

    @Test("Scribbles, signatures, checkmarks and tiny marks stay as ink (nil)")
    func freeformReturnsNil() {
        let wave = (0...120).map { CGPoint(x: 20 + CGFloat($0) * 2.5, y: 100 + sin(CGFloat($0) * 0.35) * 30) }
        #expect(SnapshotShapeRecognizer.recognize(from: wave) == nil)

        let figureEight = (0...120).map { step -> CGPoint in
            let t = CGFloat(step) / 120 * 2 * .pi
            return CGPoint(x: 200 + sin(t) * 90, y: 200 + sin(2 * t) * 45)
        }
        #expect(SnapshotShapeRecognizer.recognize(from: figureEight) == nil)

        let signature = (0...160).map { step -> CGPoint in
            let t = CGFloat(step) / 160 * 6 * .pi
            return CGPoint(x: 40 + CGFloat(step) * 1.6 + cos(t) * 22, y: 120 + sin(t) * 26 + sin(t * 0.37) * 10)
        }
        #expect(SnapshotShapeRecognizer.recognize(from: signature) == nil)

        let check = jitteryLine(from: CGPoint(x: 40, y: 100), to: CGPoint(x: 80, y: 150), steps: 15)
            + jitteryLine(from: CGPoint(x: 80, y: 150), to: CGPoint(x: 180, y: 20), steps: 30).dropFirst()
        #expect(SnapshotShapeRecognizer.recognize(from: check) == nil)

        let ell = jitteryLine(from: CGPoint(x: 40, y: 40), to: CGPoint(x: 40, y: 200), steps: 30)
            + jitteryLine(from: CGPoint(x: 40, y: 200), to: CGPoint(x: 200, y: 200), steps: 30).dropFirst()
        #expect(SnapshotShapeRecognizer.recognize(from: ell) == nil)

        #expect(SnapshotShapeRecognizer.recognize(from: [CGPoint(x: 1, y: 1)]) == nil)
        #expect(SnapshotShapeRecognizer.recognize(from: [CGPoint(x: 1, y: 1), CGPoint(x: 6, y: 4)]) == nil)
    }

    @Test("Recognized shapes map onto canvas annotation kinds")
    func annotationKindMapping() {
        let rect = CGRect(x: 1, y: 2, width: 3, height: 4)
        #expect(RecognizedShape.rectangle(rect: rect).annotationKind() == .rectangle(rect: rect, filled: false))
        #expect(RecognizedShape.ellipse(rect: rect).annotationKind(filled: true) == .ellipse(rect: rect, filled: true))
        #expect(RecognizedShape.arrow(start: .zero, end: CGPoint(x: 5, y: 5)).annotationKind() == .arrow(start: .zero, end: CGPoint(x: 5, y: 5)))
    }
}

@Suite("Snapshot Smart Geometry — Vision guides")
struct SnapshotVisionGuideMapTests {
    private let card = VisionUIElement(rect: CGRect(x: 100, y: 100, width: 300, height: 200), kind: .rectangle)
    private let title = VisionUIElement(rect: CGRect(x: 130, y: 130, width: 180, height: 24), kind: .textLine, text: "Hello world")
    private let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)

    private var map: SnapshotVisionGuideMap {
        SnapshotVisionGuideMap(elements: [card, title], logicalBounds: bounds)
    }

    @Test("Vision bottom-left normalized rects become top-left logical rects")
    func normalizedToLogical() {
        let full = CGRect(x: 0, y: 0, width: 1000, height: 500)
        let r = SnapshotVisionGuideMap.logicalRect(fromVisionNormalized: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4), in: full)
        #expect(near(r, CGRect(x: 100, y: 200, width: 300, height: 200), 0.0001))

        let region = CGRect(x: 50, y: 20, width: 200, height: 100)
        let top = SnapshotVisionGuideMap.logicalRect(fromVisionNormalized: CGRect(x: 0, y: 0.9, width: 0.5, height: 0.1), in: region)
        #expect(near(top, CGRect(x: 50, y: 20, width: 100, height: 10), 0.0001))
    }

    @Test("A rect close to a card on all four edges locks onto it with four guides")
    func rectLocksOntoElement() {
        let result = map.snapRect(CGRect(x: 104, y: 95, width: 293, height: 208))
        #expect(result.rect == card.rect)
        #expect(result.snappedElement == card)
        #expect(result.guides.count == 4)
        #expect(result.guides.contains(SnapGuideLine(axis: .vertical, position: 100, spanStart: 95, spanEnd: 303)))
    }

    @Test("Single edges snap on their own and produce Figma-style guides")
    func edgeSnapWithGuides() {
        let result = map.snapRect(CGRect(x: 94, y: 360, width: 170, height: 60))
        #expect(result.rect.minX == 100)
        #expect(result.rect.maxX == 264)
        #expect(result.rect.minY == 360)
        #expect(result.guides == [SnapGuideLine(axis: .vertical, position: 100, spanStart: 100, spanEnd: 420)])
        #expect(result.snappedElement == card)

        let centered = map.snapRect(CGRect(x: 197, y: 400, width: 100, height: 40))
        #expect(centered.rect.midX == card.rect.midX)
        #expect(centered.rect.width == 100)

        let far = map.snapRect(CGRect(x: 600, y: 450, width: 80, height: 60))
        #expect(far.rect == CGRect(x: 600, y: 450, width: 80, height: 60))
        #expect(far.guides.isEmpty)
        #expect(far.snappedElement == nil)
    }

    @Test("Points snap to element centers and edge midpoints")
    func pointSnap() {
        let tip = CGPoint(x: 405, y: 196)
        #expect(map.snapArrowTip(from: CGPoint(x: 490, y: 200), to: tip).point == CGPoint(x: 400, y: 200))
        #expect(map.snapArrowTip(from: CGPoint(x: 415, y: 196), to: tip).point == tip)
        #expect(map.snapArrowTip(from: .zero, to: CGPoint(x: 250, y: 200)).snappedElement == nil)
        let center = map.snapPoint(CGPoint(x: 247, y: 204))
        #expect(center.point == CGPoint(x: 250, y: 200))
        #expect(center.snappedElement == card)
        #expect(center.guides.count == 2)

        let edge = map.snapPoint(CGPoint(x: 405, y: 196))
        #expect(edge.point == CGPoint(x: 400, y: 200))

        let free = map.snapPoint(CGPoint(x: 600, y: 500))
        #expect(free.point == CGPoint(x: 600, y: 500))
        #expect(free.snappedElement == nil)
    }

    @Test("A highlighter stroke across a text line locks to its middle and span")
    func highlighterLock() {
        let stroke = (0...40).map { step in
            CGPoint(x: 128 + CGFloat(step) * 4.6, y: 146 + jitter(step, amplitude: 3))
        }
        let locked = map.lockHighlighterStroke(stroke)
        #expect(locked.lockedLine == title)
        #expect(locked.points == [CGPoint(x: 130, y: 142), CGPoint(x: 310, y: 142)])

        let reversed = map.lockHighlighterStroke(stroke.reversed())
        #expect(reversed.points == [CGPoint(x: 310, y: 142), CGPoint(x: 130, y: 142)])

        let partial = map.lockHighlighterStroke([CGPoint(x: 190, y: 140), CGPoint(x: 230, y: 144)])
        #expect(partial.points == [CGPoint(x: 190, y: 142), CGPoint(x: 230, y: 142)])

        let elsewhere = (0...20).map { CGPoint(x: 150 + CGFloat($0) * 5, y: 260) }
        let free = map.lockHighlighterStroke(elsewhere)
        #expect(free.lockedLine == nil)
        #expect(free.points == elsewhere)
    }

    @Test("Smart auto-framing trims uneven margins to symmetric padding")
    func smartAutoFrameSymmetric() throws {
        let messy = CGRect(x: 60, y: 92, width: 350, height: 230)
        let result = try #require(map.smartAutoFrame(currentSelection: messy, logicalBounds: bounds))
        #expect(result.rect == CGRect(x: 84, y: 84, width: 332, height: 232))
        #expect(result.paddingApplied == 16)
        #expect(result.matchedElements == 2)
    }

    @Test("Auto-framing shrinks padding evenly at the screen edge, clusters without a card, nil when empty")
    func smartAutoFrameEdgesAndClusters() throws {
        let edgeCard = VisionUIElement(rect: CGRect(x: 6, y: 40, width: 200, height: 100), kind: .rectangle)
        let edgeMap = SnapshotVisionGuideMap(elements: [edgeCard], logicalBounds: bounds)
        let edge = try #require(edgeMap.smartAutoFrame(currentSelection: CGRect(x: 0, y: 20, width: 260, height: 140), logicalBounds: bounds))
        #expect(edge.paddingApplied == 6)
        #expect(edge.rect == CGRect(x: 0, y: 34, width: 212, height: 112))

        let lines = [
            VisionUIElement(rect: CGRect(x: 200, y: 300, width: 160, height: 20), kind: .textLine, text: "one"),
            VisionUIElement(rect: CGRect(x: 200, y: 330, width: 220, height: 20), kind: .textLine, text: "two")
        ]
        let textMap = SnapshotVisionGuideMap(elements: lines, logicalBounds: bounds)
        let cluster = try #require(textMap.smartAutoFrame(currentSelection: CGRect(x: 150, y: 260, width: 330, height: 130), logicalBounds: bounds, padding: 10))
        #expect(cluster.rect == CGRect(x: 190, y: 290, width: 240, height: 70))
        #expect(cluster.matchedElements == 2)

        #expect(textMap.smartAutoFrame(currentSelection: CGRect(x: 600, y: 10, width: 100, height: 100), logicalBounds: bounds) == nil)
    }

    @Test("Normalization drops the image border, slivers and duplicates, sorted top-down")
    func normalization() {
        let region = CGRect(x: 0, y: 0, width: 400, height: 300)
        let input = [
            VisionUIElement(rect: CGRect(x: 0, y: 0, width: 400, height: 300), kind: .rectangle),
            VisionUIElement(rect: CGRect(x: 50, y: 120, width: 100, height: 60), kind: .rectangle),
            VisionUIElement(rect: CGRect(x: 51, y: 121, width: 99, height: 59), kind: .rectangle),
            VisionUIElement(rect: CGRect(x: 20, y: 30, width: 1, height: 40), kind: .rectangle),
            VisionUIElement(rect: CGRect(x: 60, y: 20, width: 120, height: 18), kind: .textLine, text: "Top")
        ]
        let out = SnapshotVisionGuideMap.normalized(input, region: region)
        #expect(out.count == 2)
        #expect(out.first?.kind == .textLine)
        #expect(out.last?.rect == CGRect(x: 50, y: 120, width: 100, height: 60))
    }
}

@Suite("Snapshot Smart Geometry — Vision end-to-end on a real CGImage")
struct SnapshotVisionAnalyzeTests {
    /// 800×500 px dark screen with a light card at top-left logical (120, 100, 520, 280)
    /// holding one dark text line.
    private func syntheticCardImage() throws -> CGImage {
        let width = 800, height = 500
        let ctx = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // CGContext is bottom-left: logical y 100…380 is context y 120…400.
        ctx.setFillColor(CGColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1))
        ctx.fill(CGRect(x: 120, y: 120, width: 520, height: 280))

        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 40, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Invoice Total 4200", attributes: attributes))
        ctx.textPosition = CGPoint(x: 170, y: 250)
        CTLineDraw(line, ctx)
        return try #require(ctx.makeImage())
    }

    @Test("analyze finds the card and its text line in logical coordinates (1x and 2x)")
    func analyzeSyntheticCard() async throws {
        let image = try syntheticCardImage()

        let map = await SnapshotVisionGuideMap.analyze(cgImage: image, logicalBounds: CGRect(x: 0, y: 0, width: 800, height: 500))
        let expectedCard = CGRect(x: 120, y: 100, width: 520, height: 280)
        let card = map.elements.first { $0.kind == .rectangle && near($0.rect, expectedCard, 6) }
        #expect(card != nil, "rectangles found: \(map.elements.filter { $0.kind == .rectangle }.map(\.rect))")
        let text = map.elements.first { $0.kind == .textLine }
        let textRect = try #require(text?.rect, "no text line found")
        #expect(expectedCard.contains(textRect))
        // Baseline at context y 250 → logical text band centered near y 235.
        #expect(abs(textRect.midY - 236) <= 12)
        #expect(text?.text?.contains("Invoice") == true)

        let crop = expectedCard.insetBy(dx: -12, dy: -12)
        let mask = Annotation(kind: .pixelate(rect: textRect.insetBy(dx: -16, dy: -14), blockSize: 40),
                              color: .black, strokeWidth: 2)
        let rendered = try #require(SnapshotStudioCompositor.render(sourceImage: image, logicalBounds: map.logicalBounds,
            selectionRect: crop, annotations: [mask], state: .init()))
        let outgoing = await SnapshotVisionGuideMap.analyze(cgImage: rendered, logicalBounds: crop)
        let prompt = SnapshotStudioAIDirector.userPrompt("Resuma", elements: outgoing.elements, selectionRect: crop)
        #expect(!prompt.contains("Invoice") && !prompt.contains("4200"))

        // Retina capture: the same pixels shown on a 400×250 logical canvas.
        let retina = await SnapshotVisionGuideMap.analyze(cgImage: image, logicalBounds: CGRect(x: 0, y: 0, width: 400, height: 250))
        #expect(retina.elements.contains { $0.kind == .rectangle && near($0.rect, CGRect(x: 60, y: 50, width: 260, height: 140), 4) })

        // Auto-frame the messy selection around the detected card.
        let framed = try #require(map.smartAutoFrame(
            currentSelection: CGRect(x: 70, y: 90, width: 600, height: 310),
            logicalBounds: map.logicalBounds
        ))
        #expect(near(framed.rect, expectedCard.insetBy(dx: -16, dy: -16), 6))
        #expect(framed.paddingApplied == 16)
    }

    @Test("analyze with a selection reads only that part and maps back to full-canvas coordinates")
    func analyzeWithSelection() async throws {
        let image = try syntheticCardImage()
        let map = await SnapshotVisionGuideMap.analyze(
            cgImage: image,
            logicalBounds: CGRect(x: 0, y: 0, width: 800, height: 500),
            selectionRect: CGRect(x: 80, y: 60, width: 620, height: 380)
        )
        #expect(map.elements.contains { $0.kind == .rectangle && near($0.rect, CGRect(x: 120, y: 100, width: 520, height: 280), 6) },
                "rectangles found: \(map.elements.filter { $0.kind == .rectangle }.map(\.rect))")
        #expect(map.elements.contains { $0.kind == .textLine && $0.text?.contains("Invoice") == true })
    }
}
