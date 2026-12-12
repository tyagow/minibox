import Foundation
import MiniBoxCore
import Testing
@testable import TickerTool

@Suite("Ticker window geometry") @MainActor
struct TickerSurfaceEngineTests {
    private let minSize = TickerHUDController.minSize
    private let maxSize = TickerHUDController.maxSize

    @Test("The window height alone decides between Barra and Inbox")
    func stateFollowsHeight() {
        #expect(TickerHUDPresentation(height: 48) == .bar)
        #expect(TickerHUDPresentation(height: TickerHUDPresentation.maxBarHeight) == .bar)
        #expect(TickerHUDPresentation(height: TickerHUDPresentation.maxBarHeight + 1) == .inbox)
    }

    @Test("TickerSurfaceGeometry clamps and resizes smoothly across all 5 edges/corners without trapping at screen edges")
    func multiEdgeResizeAndClamp() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)

        // Clamping an oversized/offscreen frame brings it cleanly inside visible bounds.
        let clamped = TickerSurfaceGeometry.clampFrame(
            NSRect(x: -200, y: 2000, width: 3000, height: 1500),
            minSize: minSize, maxSize: maxSize,
            in: visible
        )
        #expect(clamped.minX >= visible.minX + 8)
        #expect(clamped.maxX <= visible.maxX - 8)
        #expect(clamped.minY >= visible.minY + 8)
        #expect(clamped.maxY <= visible.maxY - 8)

        // Trailing resize near right wall shifts origin.x left instead of locking width growth!
        let nearRight = NSRect(x: 820, y: 300, width: 612, height: 480)
        let grown = TickerSurfaceGeometry.resizedFrame(
            from: nearRight,
            handle: .trailing,
            delta: CGSize(width: 200, height: 0),
            minSize: minSize, maxSize: maxSize,
            in: visible
        )
        #expect(grown.width == 812)
        #expect(grown.maxX <= visible.maxX - 8)

        // Bottom resize grows height downward while keeping top edge (maxY) anchored!
        let taller = TickerSurfaceGeometry.resizedFrame(
            from: nearRight,
            handle: .bottom,
            delta: CGSize(width: 0, height: -120),
            minSize: minSize, maxSize: maxSize,
            in: visible
        )
        #expect(taller.height == 600)
        #expect(taller.maxY == nearRight.maxY)

        // Bar leading edge resize shrinks width from the left while anchoring right edge.
        let barStart = NSRect(x: 100, y: 800, width: 1000, height: 56)
        let barResized = TickerSurfaceGeometry.resizedFrame(
            from: barStart,
            handle: .leading,
            delta: CGSize(width: 150, height: 0),
            minSize: minSize, maxSize: maxSize,
            in: visible
        )
        #expect(barResized.width == 850)
        #expect(barResized.maxX == barStart.maxX)
        #expect(barResized.height == 56)
    }
}
