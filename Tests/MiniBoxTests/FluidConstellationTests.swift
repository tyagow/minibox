import AppKit
import Foundation
import Testing
@testable import MiniBoxCore
@testable import PrismTool
@testable import TickerTool

@Suite("Fluid Constellation — Spring Physics, Spatial Layout & Panel Contracts")
struct FluidConstellationTests {

    // MARK: - 1. Spring Engine (Split-Plane 120Hz Physics)

    @Test func springConvergesCleanlyAndStopsMoving() {
        var engine = FluidSpringEngine()
        let start = CGPoint(x: 100, y: 800)
        let target = CGPoint(x: 100, y: 200)
        engine.setTarget(target, for: "reading", startOrigin: start, profile: .bloom)

        var frames = 0
        var moving = true
        while moving && frames < 240 {
            moving = engine.step(dt: 1.0 / 120.0)
            frames += 1
        }

        #expect(!moving)
        #expect(frames <= 144) // <= 1.2s at 120Hz
        #expect(engine.position(for: "reading") == target)
    }

    @Test func springStaysStableUnder250msFrameStall() {
        var engine = FluidSpringEngine()
        engine.setTarget(CGPoint(x: 500, y: 400), for: "lens", startOrigin: CGPoint(x: 100, y: 400), profile: .reposition)
        _ = engine.step(dt: 0.25)
        let pos = engine.position(for: "lens")!
        #expect(pos.x.isFinite && pos.y.isFinite)
        #expect(pos.x > 100 && pos.x <= 600)
    }

    @Test func springPreservesVelocityOnMidFlightRetargetWithoutJump() {
        var engine = FluidSpringEngine()
        engine.setTarget(CGPoint(x: 600, y: 500), for: "reading", startOrigin: CGPoint(x: 100, y: 500), profile: .reposition)
        for _ in 0..<10 { _ = engine.step(dt: 1.0 / 120.0) }
        let before = engine.position(for: "reading")!

        // Reverse target mid-flight — first 120Hz frame must move smoothly without snapping.
        engine.setTarget(CGPoint(x: 50, y: 500), for: "reading", profile: .reposition)
        _ = engine.step(dt: 1.0 / 120.0)
        let after = engine.position(for: "reading")!
        let jump = abs(after.x - before.x)
        #expect(jump < abs(50 - before.x) * 0.10)
    }

    @Test func reduceMotionCommitsInSingleStep() {
        var engine = FluidSpringEngine()
        let target = CGPoint(x: 420, y: 310)
        engine.setTarget(target, for: "strip", startOrigin: CGPoint(x: 10, y: 10), profile: .bloom)
        let stillMoving = engine.step(dt: 1.0 / 120.0, isCalm: true)
        #expect(!stillMoving)
        #expect(engine.position(for: "strip") == target)
    }

    @Test func pixelSnappingMatchesBackingScale() {
        let p1 = FluidSpringEngine.snapToPixel(CGPoint(x: 100.3, y: 200.7), backingScale: 1)
        #expect(p1 == CGPoint(x: 100, y: 201))
        let p2 = FluidSpringEngine.snapToPixel(CGPoint(x: 100.3, y: 200.74), backingScale: 2)
        #expect(p2 == CGPoint(x: 100.5, y: 200.5))
    }

    // MARK: - 2. Deterministic Spatial Solver (Multi-Monitor + 1.0x / 1.25x / 1.44x XL)

    @Test func spawnMatrixProducesZeroOverlapAcrossDisplaysAndScales() {
        let displays: [CGRect] = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: 0, y: 0, width: 2560, height: 1440),
            CGRect(x: -1920, y: -180, width: 1920, height: 1080) // Negative-origin external monitor
        ]
        let scales: [MiniBoxScaleMetrics] = [
            MiniBoxScaleMetrics(text: 1.0, density: .balanced),
            MiniBoxScaleMetrics(text: 1.25, density: .balanced),
            MiniBoxScaleMetrics(text: 1.44, density: .xl)
        ]

        for visible in displays {
            for scale in scales {
                let stripSize = FluidSpatialLayout.preferredSize(for: .strip, scale: scale)
                let strip = FluidSpatialLayout.clamp(
                    CGRect(x: visible.midX - stripSize.width / 2, y: visible.maxY - stripSize.height - 14,
                           width: stripSize.width, height: stripSize.height),
                    to: visible
                )
                let readingSize = FluidSpatialLayout.preferredSize(for: .reading, scale: scale)
                let reading = FluidSpatialLayout.solveReadingFrame(anchor: strip, preferredSize: readingSize, in: visible)

                #expect(visible.contains(strip))
                #expect(visible.contains(reading))
                #expect(!reading.intersects(strip))

                let lensSize = FluidSpatialLayout.preferredSize(for: .lens, lensKind: .chart, scale: scale)
                if let lens = FluidSpatialLayout.solveLensFrame(reading: reading, anchor: strip, preferredSize: lensSize, in: visible) {
                    #expect(visible.contains(lens))
                    #expect(!lens.intersects(reading))
                    #expect(!lens.intersects(strip))
                }
            }
        }
    }

    @Test func constrainedScreenGracefullyFoldsLensInline() {
        let tinyScreen = CGRect(x: 0, y: 0, width: 820, height: 700)
        let scale = MiniBoxScaleMetrics(text: 1.44, density: .xl)
        let strip = CGRect(x: 140, y: 630, width: 520, height: 54)
        let reading = FluidSpatialLayout.solveReadingFrame(
            anchor: strip,
            preferredSize: FluidSpatialLayout.preferredSize(for: .reading, scale: scale),
            in: tinyScreen
        )
        let lens = FluidSpatialLayout.solveLensFrame(
            reading: reading,
            anchor: strip,
            preferredSize: FluidSpatialLayout.preferredSize(for: .lens, lensKind: .diagram, scale: scale),
            in: tinyScreen
        )
        #expect(lens == nil)
    }

    // MARK: - 3. 3-Phase Hybrid Drag Physics

    @Test func dragRippleIsBoundedAndFrozenWhenProtected() {
        let dragged = CGRect(x: 100, y: 300, width: 400, height: 400)
        let sibling = CGRect(x: 520, y: 300, width: 260, height: 180) // 20pt gap (< 72pt)

        let ripple = FluidSpatialLayout.dragRippleOffset(dragged: dragged, sibling: sibling, isProtected: false)
        #expect(ripple.dx > 0 && ripple.dx <= FluidSpatialLayout.rippleMaxShift)

        let frozen = FluidSpatialLayout.dragRippleOffset(dragged: dragged, sibling: sibling, isProtected: true)
        #expect(frozen == .zero)
    }

    @Test func magneticSnapAlignsCleanlyWithinThreshold() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let anchor = CGRect(x: 200, y: 300, width: 400, height: 400)
        // Dropped 6pt away from ideal right gutter (600 + 12 = 612)
        let dropped = CGRect(x: 618, y: 500, width: 260, height: 200)
        let snapped = FluidSpatialLayout.magneticSnapOrigin(for: dropped, near: [anchor], in: visible)
        #expect(snapped.x == 612)
        #expect(snapped.y == 500)
    }

    @Test func dropDisplacesUnpinnedSiblingWhenOverlapExceeds15Percent() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let sibling = CGRect(x: 500, y: 300, width: 280, height: 200)
        let dropped = CGRect(x: 350, y: 260, width: 420, height: 420) // Heavy overlap > 50%

        let relocated = FluidSpatialLayout.resolveDropDisplacedSibling(
            dropped: dropped,
            sibling: sibling,
            isProtected: false,
            protectedRects: [],
            in: visible
        )
        #expect(relocated != nil)
        if let relocated {
            #expect(visible.contains(relocated))
            #expect(!relocated.intersects(dropped))
        }

        let protectedRes = FluidSpatialLayout.resolveDropDisplacedSibling(
            dropped: dropped,
            sibling: sibling,
            isProtected: true,
            protectedRects: [],
            in: visible
        )
        #expect(protectedRes == nil)
    }

    // MARK: - 4. Panel Contracts (R11, APPKIT-002, Tiered Focus) & Hoisted Remote Send Guard

    @MainActor
    @Test func fluidPanelsObeyNonActivatingSpaceAndFocusContracts() {
        let strip = FluidPanel.make(frame: CGRect(x: 100, y: 700, width: 440, height: 50), focusPolicy: .passive, accessibilityTitle: "Faixa")
        let lens = FluidPanel.make(frame: CGRect(x: 600, y: 400, width: 320, height: 220), focusPolicy: .keyOnDemand, accessibilityTitle: "Lente")
        let reading = FluidPanel.make(frame: CGRect(x: 100, y: 120, width: 480, height: 560), focusPolicy: .keyOnClick, accessibilityTitle: "Leitura")

        for panel in [strip, lens, reading] {
            #expect(panel.hidesOnDeactivate == false)
            #expect(panel.canBecomeMain == false)
            #expect(panel.isOpaque == false)
            #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
            #expect(!panel.collectionBehavior.contains(.moveToActiveSpace))
        }

        #expect(strip.canBecomeKey == false)
        #expect(lens.canBecomeKey == true)
        #expect(lens.becomesKeyOnlyIfNeeded == true)
        #expect(reading.canBecomeKey == true)
        #expect(reading.becomesKeyOnlyIfNeeded == false)
    }

    @MainActor
    @Test func hoistedSendingRemoteSurvivesModeToggleAndProtectsDraft() throws {
        let suite = "minibox.test.fluid.send.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }

        let store = TickerStore(storageURL: url)
        let action = TickerCardAction(id: "approve", label: "Aprovar", style: .primary)
        let item = try #require(store.post(
            text: "Aprovar bloqueio de IP suspeito?",
            source: "Active Defense",
            channel: "security",
            priority: .breaking,
            interaction: TickerInteractionState(interactionID: "ix-fluid-1", actions: [action])
        ))
        let hud = TickerHUDController(store: store, config: .init(defaults: defaults), urgency: .init(defaults: defaults), defaults: defaults)
        hud.open(item)

        let draft = store.decisions.draft(for: item)
        draft.isSendingRemote = true
        #expect(hud.hasUnsavedUserDraft == true)

        hud.setPresentationMode(.fluid)
        let sameDraft = store.decisions.draft(for: item)
        #expect(sameDraft.isSendingRemote == true)
        #expect(hud.presentationMode.isFluid == true)

        hud.setPresentationMode(.classic)
        #expect(store.decisions.draft(for: item).isSendingRemote == true)
    }

    @Test func fluidLensExtractorDetectsRealStructuredPayloadsOnly() {
        let plain = TickerItem(text: "Apenas texto sem métricas", source: "Agent")
        #expect(TickerFluidLensPayload.extract(from: plain) == nil)

        let withChart = TickerItem(
            text: "Latência caiu 32%",
            source: "Monitor",
            visual: TickerVisualPayload(
                metrics: [TickerMetricCard(label: "Latência", value: "184 ms", delta: "-32%", tone: .good)],
                series: TickerChartSeries(title: "TTFT", unit: "ms", points: [
                    .init(label: "10h", value: 270), .init(label: "11h", value: 184)
                ])
            )
        )
        #expect(TickerFluidLensPayload.extract(from: withChart)?.kind == .chart)

        let withMetrics = TickerItem(
            text: "Resumo numérico",
            source: "Monitor",
            visual: TickerVisualPayload(
                metrics: [TickerMetricCard(label: "Testes", value: "389/389", delta: "+12", tone: .good)]
            )
        )
        #expect(TickerFluidLensPayload.extract(from: withMetrics)?.kind == .metrics)
    }
}
