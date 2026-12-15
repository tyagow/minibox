import AppKit
import Foundation
import Testing
@testable import MiniBoxCore

/// W16F: the large visual viewer. Fit, the 25%–800% clamp, pan limits, pins that land on the same spot at every zoom,
/// and the keys (Esc, ⌘+, ⌘−, ⌘0, ← →, A–D). Pure math, no window.
@MainActor @Suite("Radar visual viewer: zoom math and keys")
struct RadarVisualZoomTests {
    private let content = CGSize(width: 800, height: 540)
    private let screen = CGSize(width: 1400, height: 820)

    @Test("Fit shows the whole visual inside the screen with its padding, clamped to 25%–800%")
    func fitScale() {
        let fit = MiniBoxVisualZoomMath.fitScale(content: content, in: screen, padding: 24)
        let widthFit: CGFloat = (1400 - 48) / 800
        let heightFit: CGFloat = (820 - 48) / 540
        let expected: CGFloat = min(widthFit, heightFit)
        #expect(abs(fit - expected) < 0.0001)
        #expect(abs(fit - 1.4296) < 0.001)
        #expect(MiniBoxVisualZoomMath.fitScale(content: CGSize(width: 40, height: 30), in: screen) == 8)
        #expect(MiniBoxVisualZoomMath.fitScale(content: CGSize(width: 40_000, height: 30_000), in: screen) == 0.25)
        #expect(MiniBoxVisualZoomMath.fitScale(content: .zero, in: screen) == 1)
    }

    @Test("Zoom is clamped to 0.25…8 and ⌘+ / ⌘− walk the steps")
    func clampAndSteps() {
        #expect(MiniBoxVisualZoomMath.clamp(0.01) == 0.25)
        #expect(MiniBoxVisualZoomMath.clamp(20) == 8)
        #expect(MiniBoxVisualZoomMath.clamp(.nan) == 1)
        #expect(MiniBoxVisualZoomMath.zoomIn(from: 1) == 1.25)
        #expect(MiniBoxVisualZoomMath.zoomIn(from: 1.43) == 1.5)
        #expect(MiniBoxVisualZoomMath.zoomIn(from: 8) == 8)
        #expect(MiniBoxVisualZoomMath.zoomOut(from: 1) == 0.75)
        #expect(MiniBoxVisualZoomMath.zoomOut(from: 0.25) == 0.25)
        let model = MiniBoxVisualZoomModel()
        model.layout(container: screen, content: content)
        for _ in 0..<30 { model.zoomIn() }
        #expect(model.effectiveScale == 8 && !model.canZoomIn)
        for _ in 0..<30 { model.zoomOut() }
        #expect(model.effectiveScale == 0.25 && !model.canZoomOut)
        model.magnify(by: 100)
        #expect(model.effectiveScale == 8)
        model.fit()
        #expect(model.isFit && model.pan == .zero && model.percentLabel == "143%")
    }

    @Test("Pan stops at the content edges; content smaller than the screen stays centered")
    func panBounds() {
        let limit = MiniBoxVisualZoomMath.panLimit(content: content, scale: 3, container: screen)
        #expect(limit == CGSize(width: (2400 - 1400) / 2, height: (1620 - 820) / 2))
        let clamped = MiniBoxVisualZoomMath.clampPan(CGSize(width: 9_999, height: -9_999), content: content, scale: 3, container: screen)
        #expect(clamped == CGSize(width: 500, height: -400))
        #expect(MiniBoxVisualZoomMath.clampPan(CGSize(width: 50, height: 50), content: content, scale: 1, container: screen) == .zero)

        let model = MiniBoxVisualZoomModel()
        model.layout(container: screen, content: content)
        model.set(3)
        model.scroll(dx: -10_000, dy: 10_000)
        #expect(model.pan == CGSize(width: -500, height: 400))
        model.dragChanged(CGSize(width: 300, height: -100))
        #expect(model.pan == CGSize(width: -200, height: 300))
        #expect(model.suppressesTap)
        model.dragEnded()
        // Shrinking back keeps the pan inside the new limits.
        model.set(1)
        #expect(model.pan == .zero)
    }

    @Test("A pin's normalized place survives every zoom and pan: placed at 300% it lands on the same spot at fit")
    func pinRoundTrip() throws {
        let points = [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.93, y: 0.07), CGPoint(x: 0.333, y: 0.871)]
        let views: [(CGFloat, CGSize)] = [(0.25, .zero), (1, .zero), (1.43, .zero), (3, CGSize(width: -320, height: 180)),
                                          (8, CGSize(width: 2_000, height: -1_500))]
        for (scale, rawPan) in views {
            let pan = MiniBoxVisualZoomMath.clampPan(rawPan, content: content, scale: scale, container: screen)
            for normalized in points {
                let onScreen = MiniBoxVisualZoomMath.containerPoint(normalized: normalized, content: content, scale: scale,
                                                                    pan: pan, container: screen)
                let back = try #require(MiniBoxVisualZoomMath.normalized(onScreen, content: content, scale: scale,
                                                                          pan: pan, container: screen))
                #expect(abs(back.x - normalized.x) < 1e-9 && abs(back.y - normalized.y) < 1e-9)
            }
        }
        // The card stores a pin through MiniBoxVisualPinGeometry against the rendered frame: the same percent at any size.
        let zoomed = CGSize(width: 800 * 3, height: 540 * 3), small = CGSize(width: 800 * 0.62, height: 540 * 0.62)
        let pin = try #require(MiniBoxVisualPinGeometry.makePin(number: 1, variantID: "a", location: CGPoint(x: 0.42 * zoomed.width, y: 0.66 * zoomed.height),
                                                                renderedRect: CGRect(origin: .zero, size: zoomed), viewport: content))
        #expect(pin.xPct == 42 && pin.yPct == 66)
        let inCard = CGPoint(x: CGFloat(pin.xPct) / 100 * small.width, y: CGFloat(pin.yPct) / 100 * small.height)
        let again = try #require(MiniBoxVisualPinGeometry.makePin(number: 1, variantID: "a", location: inCard,
                                                                  renderedRect: CGRect(origin: .zero, size: small), viewport: content))
        #expect(again.xPct == pin.xPct && again.yPct == pin.yPct && again.viewportX == pin.viewportX)
        // Outside the content is no pin.
        #expect(MiniBoxVisualZoomMath.normalized(CGPoint(x: 1, y: 1), content: content, scale: 1, pan: .zero, container: screen) == nil)
    }

    @Test("Zooming at a point keeps that point of the visual under the pointer")
    func zoomAtAnchor() throws {
        let model = MiniBoxVisualZoomModel()
        model.layout(container: screen, content: content)
        let anchor = CGPoint(x: 900, y: 300)
        let before = try #require(MiniBoxVisualZoomMath.normalized(anchor, content: content, scale: model.effectiveScale,
                                                                   pan: model.pan, container: screen))
        model.set(3, anchor: anchor)
        let after = try #require(MiniBoxVisualZoomMath.normalized(anchor, content: content, scale: 3, pan: model.pan, container: screen))
        #expect(abs(after.x - before.x) < 1e-6 && abs(after.y - before.y) < 1e-6)
        // Double click: 100% where clicked, then back to fit.
        model.toggleActualSize(anchor: anchor)
        #expect(model.effectiveScale == 1 && !model.isFit)
        model.toggleActualSize(anchor: anchor)
        #expect(model.isFit)
    }

    @Test("Keys: Esc closes, ⌘+ ⌘= ⌘− ⌘0 zoom, ← → and A–D pick options, plain + and ⌘A do nothing")
    func keys() {
        func command(_ code: UInt16, _ chars: String, _ mods: NSEvent.ModifierFlags = []) -> MiniBoxVisualViewerCommand? {
            MiniBoxVisualViewerKeys.command(keyCode: code, characters: chars, modifiers: mods)
        }
        #expect(command(53, "\u{1b}") == .close)
        #expect(command(24, "=", .command) == .zoomIn)
        #expect(command(24, "+", [.command, .shift]) == .zoomIn)
        #expect(command(69, "+", .command) == .zoomIn)
        #expect(command(27, "-", .command) == .zoomOut)
        #expect(command(29, "0", .command) == .fit)
        #expect(command(82, "0", .command) == .fit)
        #expect(command(123, "") == .previousVariant)
        #expect(command(124, "") == .nextVariant)
        #expect(command(0, "a") == .variant(0))
        #expect(command(2, "D") == .variant(3))
        #expect(command(24, "=") == nil)
        #expect(command(0, "a", .command) == nil)
        #expect(command(4, "h") == nil)
    }

    @Test("The viewer's keys drive its own model and the card's option binding")
    func viewerRoutesKeys() {
        let viewer = MiniBoxVisualViewer()
        viewer.model.layout(container: screen, content: content)
        viewer.perform(.zoomIn)
        #expect(viewer.model.effectiveScale == 1.5)
        viewer.perform(.zoomOut)
        #expect(viewer.model.effectiveScale == 1.25)
        viewer.perform(.fit)
        #expect(viewer.model.isFit)
        #expect(MiniBoxVisualViewer.variant(after: .nextVariant, current: "a", in: ["a", "b", "c"]) == "b")
        #expect(MiniBoxVisualViewer.variant(after: .nextVariant, current: "c", in: ["a", "b", "c"]) == "c")
        #expect(MiniBoxVisualViewer.variant(after: .previousVariant, current: "a", in: ["a", "b", "c"]) == "a")
        #expect(MiniBoxVisualViewer.variant(after: .variant(2), current: "a", in: ["a", "b", "c"]) == "c")
        #expect(MiniBoxVisualViewer.variant(after: .variant(3), current: "a", in: ["a", "b", "c"]) == nil)
    }

    @Test("The viewer opens on the screen that shows most of the card's window")
    func viewerScreen() {
        let left = CGRect(x: 0, y: 0, width: 1440, height: 875), right = CGRect(x: 1440, y: 0, width: 2560, height: 1415)
        let detached = CGRect(x: 1700, y: 300, width: 520, height: 700)
        #expect(MiniBoxVisualViewer.frame(for: detached, screens: [left, right], pointer: CGPoint(x: 10, y: 10)) == right)
        #expect(MiniBoxVisualViewer.frame(for: nil, screens: [left, right], pointer: CGPoint(x: 10, y: 10)) == left)
        #expect(MiniBoxVisualViewer.frame(for: nil, screens: [], pointer: .zero) == nil)
    }

    @Test("The card's canvas follows its width: no thumbnail at 520 pt, room for the decision at 1440 pt")
    func inlineCanvasHeight() {
        let mock = CGSize(width: 800, height: 540)
        let detached = MiniBoxVisualMockReviewView.inlineCanvasHeight(width: 496, viewport: mock, glassCard: true)
        #expect(abs(detached - ((496 - 24) * 540 / 800 + 24)) < 0.001)
        #expect(detached > 300)
        // Before W16F the detached card was 220 pt tall and the 800×540 visual drew at 36%.
        let fit = min((496 - 24) / 800, (detached - 24) / 540)
        #expect(fit > 0.58)
        #expect(MiniBoxVisualMockReviewView.inlineCanvasHeight(width: 1100, viewport: mock, glassCard: false) == 620)
        #expect(MiniBoxVisualMockReviewView.inlineCanvasHeight(width: 300, viewport: CGSize(width: 400, height: 1200), glassCard: true) == 560)
    }
}
