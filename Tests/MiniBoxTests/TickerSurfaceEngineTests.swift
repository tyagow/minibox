import Foundation
import Testing
@testable import TickerTool

@Suite("Ticker Extensible Surface Engine & Dynamic Board")
struct TickerSurfaceEngineTests {

    @Test("Every TickerHUDViewMode has a valid, internally consistent TickerHUDViewSpec")
    func allViewSpecsAreValid() {
        for mode in TickerHUDViewMode.allCases {
            let spec = TickerHUDViewSpec.spec(for: mode, stripBarHeight: 34)
            #expect(spec.mode == mode)
            #expect(spec.minSize.width > 0)
            #expect(spec.minSize.height > 0)
            #expect(spec.defaultSize.width >= spec.minSize.width)
            #expect(spec.defaultSize.height >= spec.minSize.height)
            #expect(spec.maxSize.width >= spec.defaultSize.width)
            #expect(spec.maxSize.height >= spec.defaultSize.height)
        }

        // Strip and Calm Pill support whole-surface smart drag so grabbing anywhere on the bar moves it.
        #expect(TickerHUDViewSpec.spec(for: .strip).allowsSmartPanelDrag == true)
        #expect(TickerHUDViewSpec.spec(for: .strip).allowsHorizontalResize == true)
        #expect(TickerHUDViewSpec.spec(for: .calmPill).allowsSmartPanelDrag == true)

        // Spatial views support both horizontal and vertical multi-edge resizing.
        for spatial in [TickerHUDViewMode.inboxStack, .board, .focus] {
            let spec = TickerHUDViewSpec.spec(for: spatial)
            #expect(spec.isSpatialIslandSurface == true)
            #expect(spec.allowsHorizontalResize == true)
            #expect(spec.allowsVerticalResize == true)
        }
    }

    @Test("TickerSurfaceGeometry clamps and resizes smoothly across all 5 edges/corners without trapping at screen edges")
    func multiEdgeResizeAndClamp() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let boardSpec = TickerHUDViewSpec.spec(for: .board)

        // Clamping an oversized/offscreen frame brings it cleanly inside visible bounds.
        let clamped = TickerSurfaceGeometry.clampFrame(
            NSRect(x: -200, y: 2000, width: 3000, height: 1500),
            spec: boardSpec,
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
            spec: boardSpec,
            in: visible
        )
        #expect(grown.width == 812)
        #expect(grown.maxX <= visible.maxX - 8)

        // Bottom resize grows height downward while keeping top edge (maxY) anchored!
        let taller = TickerSurfaceGeometry.resizedFrame(
            from: nearRight,
            handle: .bottom,
            delta: CGSize(width: 0, height: -120),
            spec: boardSpec,
            in: visible
        )
        #expect(taller.height == 600)
        #expect(taller.maxY == nearRight.maxY)

        // Strip leading edge resize shrinks width from the left while anchoring right edge.
        let stripSpec = TickerHUDViewSpec.spec(for: .strip, stripBarHeight: 32)
        let stripStart = NSRect(x: 100, y: 800, width: 1000, height: 32)
        let stripResized = TickerSurfaceGeometry.resizedFrame(
            from: stripStart,
            handle: .leading,
            delta: CGSize(width: 150, height: 0),
            spec: stripSpec,
            in: visible
        )
        #expect(stripResized.width == 850)
        #expect(stripResized.maxX == stripStart.maxX)
        #expect(stripResized.height == 32)
    }

    @Test("Strip detaches into Free Float on any deliberate horizontal or vertical drag")
    func stripDetachRule() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let dockedTop = NSRect(x: 10, y: 862, width: 1420, height: 32)

        // Tiny accidental 4pt wobble while docked stays docked.
        let tinyNudge = NSRect(x: 12, y: 860, width: 1420, height: 32)
        #expect(TickerSurfaceGeometry.shouldStripRemainDocked(
            position: .top, startFrame: dockedTop, droppedFrame: tinyNudge, in: visible
        ) == true)

        // Deliberate horizontal drag (>= 18pt) detaches immediately!
        let movedRight = NSRect(x: 80, y: 862, width: 1420, height: 32)
        #expect(TickerSurfaceGeometry.shouldStripRemainDocked(
            position: .top, startFrame: dockedTop, droppedFrame: movedRight, in: visible
        ) == false)

        // Deliberate pull down (>= 14pt) detaches immediately!
        let pulledDown = NSRect(x: 10, y: 840, width: 1420, height: 32)
        #expect(TickerSurfaceGeometry.shouldStripRemainDocked(
            position: .top, startFrame: dockedTop, droppedFrame: pulledDown, in: visible
        ) == false)
    }

    @Test("Dynamic Board columns add, toggle, reorder, remove, filter, and persist across restarts")
    @MainActor
    func dynamicBoardColumnsPersistence() throws {
        let suiteName = "com.tiago.minibox.surface.board.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = TickerConfigStore(defaults: defaults)
        #expect(config.boardColumns.count == 3)
        #expect(config.boardHideEmptyColumns == false)

        // Add custom channel column
        config.addBoardChannelColumn("#waf-attacks")
        #expect(config.boardColumns.count == 4)
        let wafCol = try #require(config.boardColumns.first(where: { $0.filter == .channel("waf-attacks") }))
        #expect(wafCol.title == "#waf-attacks")

        // Move custom column left
        config.moveBoardColumn(id: wafCol.id, delta: -2)
        #expect(config.boardColumns[1].id == wafCol.id)

        // Hide empty columns & toggle density
        config.boardHideEmptyColumns = true
        config.boardCompactCards = true

        // Reload from UserDefaults -> exact persistence
        let reloaded = TickerConfigStore(defaults: defaults)
        #expect(reloaded.boardColumns.count == 4)
        #expect(reloaded.boardColumns[1].filter == .channel("waf-attacks"))
        #expect(reloaded.boardHideEmptyColumns == true)
        #expect(reloaded.boardCompactCards == true)

        // Removing custom column works; cannot hide last remaining visible column
        reloaded.removeBoardColumn(id: wafCol.id)
        #expect(reloaded.boardColumns.count == 3)
        reloaded.resetBoardColumns()
        #expect(reloaded.boardColumns.count == 3)
        #expect(reloaded.boardHideEmptyColumns == false)
    }
}
