import AppKit
import Foundation
import SwiftUI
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

        // Regression: passive non-key Fluid panels (`Faixa`, `Resposta`) MUST accept first mouse so Buttons fire on click #1.
        let coord = FluidSceneCoordinator()
        let hosted = coord.upsert(
            role: .strip,
            targetFrame: CGRect(x: 100, y: 700, width: 440, height: 50),
            focusPolicy: .passive,
            accessibilityTitle: "Faixa",
            content: Text("Test")
        )
        #expect(hosted.contentView?.acceptsFirstMouse(for: nil) == true)
        coord.dismissAll(immediate: true)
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

    @MainActor
    @Test func archivedRemoteStreamItemDoesNotResurrectOnIdenticalReplay() throws {
        final class MemoryTokens: TickerTokenStoring, @unchecked Sendable {
            private var map: [UUID: String] = [:]
            func setToken(_ token: String, forStreamID id: UUID) { map[id] = token }
            func token(forStreamID id: UUID) -> String? { map[id] }
            func removeToken(forStreamID id: UUID) { map.removeValue(forKey: id) }
        }

        let suite = "minibox.test.stream.archive.\(UUID())"
        let boardURL = FileManager.default.temporaryDirectory.appendingPathComponent(suite + "-board.json")
        let streamsURL = FileManager.default.temporaryDirectory.appendingPathComponent(suite + "-streams.json")
        defer {
            try? FileManager.default.removeItem(at: boardURL)
            try? FileManager.default.removeItem(at: streamsURL)
        }

        let store = TickerStore(storageURL: boardURL)
        let manager = TickerRemoteStreamManager(store: store, tokenStore: MemoryTokens(), storageURL: streamsURL)
        let stream = try manager.addStream(
            name: "Active Defense",
            baseURL: "https://defense.example.ts.net",
            subscriberToken: "tok_test_123",
            subscribeAllChannels: true
        )
        manager.disconnect(streamID: stream.id)

        let eventJSON = """
        {
          "channel": "security",
          "text": "[CONTAINED] waf_attack on 35.88.61.64",
          "details": "Blocked by WAF",
          "full_content": "Evidence line 1\\nEvidence line 2",
          "source": "Active Defense",
          "priority": "urgent",
          "status": "mitigated",
          "dedupe_key": "inc_3c85d5e4e380"
        }
        """
        let event = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data(eventJSON.utf8))

        let posted = try #require(manager.ingest(event: event, streamID: stream.id))
        #expect(store.activeItems.count == 1)
        #expect(store.archive(id: posted.id) != nil)
        #expect(store.activeItems.isEmpty)
        #expect(store.archivedItems.count == 1)

        // Identical SSE replay must NOT resurrect the archived item.
        let replayed = manager.ingest(event: event, streamID: stream.id)
        #expect(replayed == nil)
        #expect(store.activeItems.isEmpty)

        // Genuinely updated content on the same dedupe key DOES surface cleanly.
        let updatedJSON = """
        {
          "channel": "security",
          "text": "[ESCALATED] waf_attack on 35.88.61.64",
          "details": "New wave detected",
          "full_content": "Evidence line 1\\nWave 2 escalated",
          "source": "Active Defense",
          "priority": "breaking",
          "status": "active",
          "dedupe_key": "inc_3c85d5e4e380"
        }
        """
        let updatedEvent = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data(updatedJSON.utf8))
        let resurfaced = manager.ingest(event: updatedEvent, streamID: stream.id)
        #expect(resurfaced != nil)
        #expect(store.activeItems.count == 1)
    }

    @MainActor
    @Test func informationalBlocksDigestAndKeylessArchiveSurviveRestartAndSnapshotReplay() throws {
        final class MemoryTokens: TickerTokenStoring, @unchecked Sendable {
            private var map: [UUID: String] = [:]
            func setToken(_ token: String, forStreamID id: UUID) { map[id] = token }
            func token(forStreamID id: UUID) -> String? { map[id] }
            func removeToken(forStreamID id: UUID) { map.removeValue(forKey: id) }
        }

        let suite = "minibox.test.stream.hardened.\(UUID())"
        let boardURL = FileManager.default.temporaryDirectory.appendingPathComponent(suite + "-board.json")
        let streamsURL = FileManager.default.temporaryDirectory.appendingPathComponent(suite + "-streams.json")
        defer {
            try? FileManager.default.removeItem(at: boardURL)
            try? FileManager.default.removeItem(at: streamsURL)
        }

        let tokens = MemoryTokens()
        let store = TickerStore(storageURL: boardURL)
        let manager = TickerRemoteStreamManager(store: store, tokenStore: tokens, storageURL: streamsURL)
        let stream = try manager.addStream(
            name: "Active Defense",
            baseURL: "https://defense.example.ts.net",
            subscriberToken: "tok_test_456",
            subscribeAllChannels: true
        )
        manager.disconnect(streamID: stream.id)

        // 1. Informational event with valid callout block (gets a fresh synthetic UUID on each replay).
        let blockEventJSON = """
        {
          "channel": "security",
          "text": "[INFO] WAF Coverage Audit",
          "details": "30 unprotected origins",
          "source": "Active Defense",
          "priority": "normal",
          "dedupe_key": "audit_blocks_1",
          "blocks": [
            { "type": "callout", "tone": "warn", "text": "Unprotected: 30" }
          ]
        }
        """
        let blockEvent = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data(blockEventJSON.utf8))
        let postedBlocks = try #require(manager.ingest(event: blockEvent, streamID: stream.id))
        #expect(postedBlocks.interaction?.blocks.count == 1)
        #expect(store.archive(id: postedBlocks.id) != nil)
        #expect(manager.ingest(event: blockEvent, streamID: stream.id) == nil)

        // 2. Priority escalation with identical prose MUST surface!
        let escalatedPriorityJSON = """
        {
          "channel": "security",
          "text": "[INFO] WAF Coverage Audit",
          "details": "30 unprotected origins",
          "source": "Active Defense",
          "priority": "breaking",
          "dedupe_key": "audit_blocks_1",
          "blocks": [
            { "type": "markdown", "markdown": "Unprotected: 30" }
          ]
        }
        """
        let escalatedEvent = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data(escalatedPriorityJSON.utf8))
        let escalatedItem = manager.ingest(event: escalatedEvent, streamID: stream.id)
        #expect(escalatedItem != nil)
        if let escalatedItem { _ = store.archive(id: escalatedItem.id) }

        // 3. Volatile Status Digest timestamp change must NOT resurrect archived digest.
        let digest1 = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data("""
        {
          "channel": "security",
          "text": "Status Digest (10:11 UTC)",
          "details": "All sensors nominal",
          "source": "Active Defense",
          "priority": "normal",
          "dedupe_key": "digest_main"
        }
        """.utf8))
        let digest2 = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data("""
        {
          "channel": "security",
          "text": "Status Digest (10:26 UTC)",
          "details": "All sensors nominal",
          "source": "Active Defense",
          "priority": "normal",
          "dedupe_key": "digest_main"
        }
        """.utf8))
        let postedDigest = try #require(manager.ingest(event: digest1, streamID: stream.id))
        #expect(store.archive(id: postedDigest.id) != nil)
        #expect(manager.ingest(event: digest2, streamID: stream.id) == nil)

        // 4. Keyless event stays suppressed across store restart, and historical snapshot replay doesn't resurrect archived revision.
        let keylessEvent = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data("""
        {
          "channel": "security",
          "text": "Keyless notice from WAF",
          "source": "Active Defense",
          "priority": "normal"
        }
        """.utf8))
        let postedKeyless = try #require(manager.ingest(event: keylessEvent, streamID: stream.id))
        #expect(store.archive(id: postedKeyless.id) != nil)

        // Simulate app restart with fresh TickerStore and TickerRemoteStreamManager reading persisted board + streams.
        let reloadedStore = TickerStore(storageURL: boardURL)
        let reloadedManager = TickerRemoteStreamManager(store: reloadedStore, tokenStore: tokens, storageURL: streamsURL)
        reloadedManager.disconnect(streamID: stream.id)
        #expect(reloadedManager.ingest(event: keylessEvent, streamID: stream.id) == nil)

        // Historical snapshot with [oldRevision, alreadyArchivedLatestRevision] must NOT resurrect.
        let oldRev = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data("""
        {
          "channel": "security",
          "text": "[INFO] WAF Coverage Audit (old draft)",
          "details": "25 unprotected origins",
          "source": "Active Defense",
          "priority": "normal",
          "dedupe_key": "audit_blocks_1"
        }
        """.utf8))
        reloadedManager.ingestSnapshot(events: [oldRev, escalatedEvent], streamID: stream.id)
        #expect(reloadedStore.activeItems.isEmpty)

        // Explicit restore clears the suppression fingerprint.
        #expect(reloadedStore.restoreArchived(id: postedKeyless.id) == true)
        #expect(reloadedStore.activeItems.count == 1)
    }

    @MainActor
    @Test func archivingInOneRadarControllerReconcilesSecondHostFrozenItems() throws {
        let suite = "minibox.test.dualhost.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let boardURL = FileManager.default.temporaryDirectory.appendingPathComponent(suite + "-board.json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: boardURL)
        }

        let store = TickerStore(storageURL: boardURL)
        let reader = TickerReader { _, _ in "{}" }
        let floating = TickerHUDController(store: store, config: .init(defaults: defaults), urgency: .init(defaults: defaults), place: .floating, defaults: defaults, reader: reader)
        let main = TickerHUDController(store: store, config: .init(defaults: defaults), urgency: .init(defaults: defaults), place: .main, defaults: defaults, reader: reader)

        let item = try #require(store.post(text: "Alert to archive", source: "Active Defense", priority: .urgent))
        floating.open(item)
        #expect(floating.frozenItems?.contains(where: { $0.id == item.id }) == true)
        #expect(floating.state.selectedItemID == item.id)

        // Archive from the SECOND host (main window) and verify floating immediately drops it.
        main.archiveItem(item)
        #expect(floating.frozenItems?.contains(where: { $0.id == item.id }) != true)
        #expect(floating.state.selectedItemID == nil)
    }

    @MainActor
    @Test func overlappingVisualMockPinsAreSeparatedIntoDistinctHitTargets() {
        let pins = [
            MiniBoxVisualPin(id: "p1", number: 1, variantID: "A", xPct: 50, yPct: 50, viewportX: 400, viewportY: 300, note: "First"),
            MiniBoxVisualPin(id: "p2", number: 2, variantID: "A", xPct: 51, yPct: 50, viewportX: 408, viewportY: 300, note: "Second"),
        ]
        let centers = MiniBoxVisualMockReviewView.resolvedPinCenters(pins, in: CGSize(width: 600, height: 420))
        let p1 = centers["p1"]!
        let p2 = centers["p2"]!
        #expect(hypot(p2.x - p1.x, p2.y - p1.y) >= 28)
        // 3 coincident corner pins must still separate >= 28pt.
        let cornerPins = [
            MiniBoxVisualPin(id: "c1", number: 1, variantID: "A", xPct: 0, yPct: 0, viewportX: 0, viewportY: 0, note: "Corner 1"),
            MiniBoxVisualPin(id: "c2", number: 2, variantID: "A", xPct: 0, yPct: 0, viewportX: 0, viewportY: 0, note: "Corner 2"),
            MiniBoxVisualPin(id: "c3", number: 3, variantID: "A", xPct: 0, yPct: 0, viewportX: 0, viewportY: 0, note: "Corner 3"),
        ]
        let cornerCenters = MiniBoxVisualMockReviewView.resolvedPinCenters(cornerPins, in: CGSize(width: 600, height: 420))
        let pts = ["c1", "c2", "c3"].compactMap { cornerCenters[$0] }
        #expect(pts.count == 3)
        for i in 0..<pts.count {
            for j in (i + 1)..<pts.count {
                #expect(hypot(pts[j].x - pts[i].x, pts[j].y - pts[i].y) >= 28)
            }
        }
    }

    @MainActor
    @Test func auditProbesBSUpgradeCorruptBoardNewestFirstAndCrossStreamIsolation() throws {
        final class MemoryTokens: TickerTokenStoring, @unchecked Sendable {
            private var map: [UUID: String] = [:]
            func setToken(_ token: String, forStreamID id: UUID) { map[id] = token }
            func token(forStreamID id: UUID) -> String? { map[id] }
            func removeToken(forStreamID id: UUID) { map.removeValue(forKey: id) }
        }

        let suite = "minibox.test.audit.probes.\(UUID())"
        let boardURL = FileManager.default.temporaryDirectory.appendingPathComponent(suite + "-board.json")
        let streamsURL = FileManager.default.temporaryDirectory.appendingPathComponent(suite + "-streams.json")
        defer {
            try? FileManager.default.removeItem(at: boardURL)
            try? FileManager.default.removeItem(at: streamsURL)
        }

        let tokens = MemoryTokens()
        let store = TickerStore(storageURL: boardURL)
        let manager = TickerRemoteStreamManager(store: store, tokenStore: tokens, storageURL: streamsURL)
        let stream1 = try manager.addStream(name: "Active Defense", baseURL: "https://defense.example.ts.net", subscriberToken: "tok_1", subscribeAllChannels: true)
        let stream2 = try manager.addStream(name: "Active Defense EU", baseURL: "https://defense-eu.example.ts.net", subscriberToken: "tok_2", subscribeAllChannels: true)
        manager.disconnect(streamID: stream1.id)
        manager.disconnect(streamID: stream2.id)

        // Probe B (Opus + Astra): [NEEDS DECISION] with actions -> [CONTAINED] without actions -> archive -> replay [CONTAINED] must NOT resurrect.
        let decisionEv = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data("""
        {
          "channel": "security",
          "text": "[NEEDS DECISION] Block 80.253.249.42",
          "details": "412 requests in 60s",
          "source": "Active Defense",
          "priority": "breaking",
          "status": "active",
          "dedupe_key": "inc_probe_b",
          "interaction": {
            "interaction_id": "ix_probe_b",
            "status": "pending",
            "actions": [
              { "id": "block", "label": "Block IP", "style": "destructive" }
            ]
          }
        }
        """.utf8))
        let containedEv = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data("""
        {
          "channel": "security",
          "text": "[CONTAINED] 80.253.249.42 mitigated",
          "source": "Active Defense",
          "priority": "normal",
          "status": "mitigated",
          "dedupe_key": "inc_probe_b"
        }
        """.utf8))
        _ = try #require(manager.ingest(event: decisionEv, streamID: stream1.id))
        let mergedB = try #require(manager.ingest(event: containedEv, streamID: stream1.id))
        #expect(store.archive(id: mergedB.id) != nil)
        #expect(manager.ingest(event: containedEv, streamID: stream1.id) == nil)

        // Probe S: partial update omits `details` -> archive -> replay partial update must NOT resurrect.
        let fullS = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data("""
        {
          "channel": "security",
          "text": "Partial update incident",
          "details": "Initial rich details",
          "source": "Active Defense",
          "priority": "urgent",
          "dedupe_key": "inc_probe_s"
        }
        """.utf8))
        let slimS = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data("""
        {
          "channel": "security",
          "text": "Partial update incident (updated)",
          "source": "Active Defense",
          "priority": "normal",
          "dedupe_key": "inc_probe_s"
        }
        """.utf8))
        _ = try #require(manager.ingest(event: fullS, streamID: stream1.id))
        let mergedS = try #require(manager.ingest(event: slimS, streamID: stream1.id))
        #expect(store.archive(id: mergedS.id) != nil)
        #expect(manager.ingest(event: slimS, streamID: stream1.id) == nil)

        // Astra P1 #4: Expired interaction reopened as pending with same actions MUST surface.
        let expiredEv = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data("""
        {
          "channel": "security",
          "text": "[NEEDS DECISION] Reopen test",
          "source": "Active Defense",
          "priority": "urgent",
          "dedupe_key": "inc_reopen",
          "interaction": {
            "interaction_id": "ix_reopen_1",
            "status": "expired",
            "actions": [{ "id": "block", "label": "Block", "style": "destructive" }]
          }
        }
        """.utf8))
        let reopenedEv = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data("""
        {
          "channel": "security",
          "text": "[NEEDS DECISION] Reopen test",
          "source": "Active Defense",
          "priority": "urgent",
          "dedupe_key": "inc_reopen",
          "interaction": {
            "interaction_id": "ix_reopen_1",
            "status": "pending",
            "actions": [{ "id": "block", "label": "Block", "style": "destructive" }]
          }
        }
        """.utf8))
        let postedExp = try #require(manager.ingest(event: expiredEv, streamID: stream1.id))
        #expect(store.archive(id: postedExp.id) != nil)
        #expect(manager.ingest(event: reopenedEv, streamID: stream1.id) != nil)

        // Astra P1 #5: Newest-first snapshot [archivedNewer, olderDraft] must NOT resurrect archived incident.
        let newestFirstOlder = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data("""
        {
          "channel": "security",
          "text": "[ACTIVE] 80.253.249.42 initial alert",
          "source": "Active Defense",
          "priority": "urgent",
          "dedupe_key": "inc_probe_b",
          "timestamp": "2026-12-13T10:00:00Z"
        }
        """.utf8))
        let newestFirstArchived = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data("""
        {
          "channel": "security",
          "text": "[CONTAINED] 80.253.249.42 mitigated",
          "source": "Active Defense",
          "priority": "normal",
          "status": "mitigated",
          "dedupe_key": "inc_probe_b",
          "timestamp": "2026-12-13T10:15:00Z"
        }
        """.utf8))
        let countBeforeSnapshot = store.activeItems.count
        manager.ingestSnapshot(events: [newestFirstArchived, newestFirstOlder], streamID: stream1.id)
        #expect(store.activeItems.count == countBeforeSnapshot)

        // Astra P1 #6: Direct store posts from two distinct streams sharing raw dedupeKey stay isolated.
        let s1Direct = try #require(store.post(text: "Raw key alert", source: "S1", streamID: stream1.id, dedupeKey: "raw_shared_key"))
        #expect(store.archive(id: s1Direct.id) != nil)
        let s2Direct = store.post(text: "Raw key alert", source: "S1", streamID: stream2.id, dedupeKey: "raw_shared_key")
        #expect(s2Direct != nil)

        // Astra P0 #1 (Upgrade backfill) + Opus P1-1 (Probe C: one corrupt fingerprint entry must NOT wipe the board!).
        let rawData = try Data(contentsOf: boardURL)
        var jsonObj = try #require(try JSONSerialization.jsonObject(with: rawData) as? [String: Any])
        // Simulate older board + corrupt fingerprint entry.
        jsonObj["archivedRemoteFingerprints"] = [
            "corrupt_key": ["not_a_valid_fingerprint": 123]
        ]
        let mutatedData = try JSONSerialization.data(withJSONObject: jsonObj)
        try mutatedData.write(to: boardURL, options: .atomic)

        let recoveredStore = TickerStore(storageURL: boardURL)
        #expect(!recoveredStore.activeItems.isEmpty)
        #expect(!recoveredStore.archivedItems.isEmpty)
        // Backfilled archive fingerprint from archivedItems still suppresses identical replay of `inc_probe_b`!
        let recoveredManager = TickerRemoteStreamManager(store: recoveredStore, tokenStore: tokens, storageURL: streamsURL)
        recoveredManager.disconnect(streamID: stream1.id)
        #expect(recoveredManager.ingest(event: containedEv, streamID: stream1.id) == nil)
    }

    @MainActor
    @Test func fluidLensExtractsVisualMockAndLocalLoopbackPrototypeForDetachedStage() {
        let brainReviewCard = TickerItem(
            text: "Escolha como você quer revisar os PRs: 5 protótipos prontos",
            details: "Abra: http://127.0.0.1:8794/",
            source: "brain-review",
            priority: .urgent
        )
        let extractedLocal = TickerFluidLensPayload.extract(from: brainReviewCard)
        #expect(extractedLocal?.kind == .localPrototype)

        let externalCard = TickerItem(
            text: "Check external docs",
            details: "Open https://example.com/demo",
            source: "Codex"
        )
        #expect(TickerFluidLensPayload.extract(from: externalCard) == nil)

        let mockPayload = TickerParsedVisualMock(
            mockID: "mock_detach_test",
            title: "Layout Review",
            viewport: TickerParsedVisualMockViewport(width: 800, height: 500),
            allowPins: true,
            variants: [
                TickerParsedVisualMockVariant(id: "A", label: "Option A", payload: .html("<h1>A</h1>")),
                TickerParsedVisualMockVariant(id: "B", label: "Option B", payload: .html("<h1>B</h1>")),
            ]
        )
        let mockCard = TickerItem(
            text: "Review UI variants",
            details: "Also at http://127.0.0.1:8794/",
            source: "Codex VPS",
            visual: TickerVisualPayload(visualMock: mockPayload)
        )
        let extractedMock = TickerFluidLensPayload.extract(from: mockCard)
        #expect(extractedMock?.kind == .visualMock)

        // Verify detached prototype stage solves beside Leitura without overlap on a standard desktop.
        let desktop = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let strip = CGRect(x: 624, y: 1016, width: 480, height: 50)
        let reading = CGRect(x: 64, y: 500, width: 520, height: 480)
        let lensSize = FluidSpatialLayout.preferredSize(for: .lens, lensKind: .visualMock, scale: MiniBoxScaleMetrics(text: 1.0))
        let lensRect = FluidSpatialLayout.solveLensFrame(reading: reading, anchor: strip, preferredSize: lensSize, in: desktop)
        #expect(lensRect != nil)
        if let lensRect {
            #expect(!lensRect.intersects(reading))
            #expect(lensRect.width >= 600)
        }

        // Security gate (Opus P1-1): RSS feeds & remote streams mentioning localhost MUST NOT surface local prototype stage.
        let rssCard = TickerItem(
            text: "Malicious RSS post",
            details: "Click http://127.0.0.1:5000/api/reset",
            source: "External Blog",
            urlString: "http://127.0.0.1:5000/api/reset",
            dedupeKey: "feed:\(UUID().uuidString):post-1"
        )
        #expect(!rssCard.isTrustedForLocalPrototype)
        #expect(TickerFluidLensPayload.extract(from: rssCard) == nil)

        let remoteStreamCard = TickerItem(
            text: "Remote agent status",
            details: "Local endpoint http://localhost:8080/healthz",
            source: "Active Defense",
            streamID: UUID()
        )
        #expect(!remoteStreamCard.isTrustedForLocalPrototype)
        #expect(TickerFluidLensPayload.extract(from: remoteStreamCard) == nil)

        // Priority gate (Opus P2-9): real diagram lens wins over casual localhost mention.
        let diagramCard = TickerItem(
            text: "Service architecture",
            details: "Dev server at http://127.0.0.1:8794/",
            source: "Codex",
            visual: TickerVisualPayload(diagramMermaid: "flowchart LR\nA --> B")
        )
        #expect(TickerFluidLensPayload.extract(from: diagramCard)?.kind == .diagram)

        // Stable pin numbering (Opus P2-6): deleting pin #1 preserves #2 and #3.
        let decisions = TickerDecisionSession()
        let draft = decisions.draft(for: mockCard)
        let sandboxMock = TickerReadingView.sandboxMock(from: mockPayload)!
        let binding = TickerReadingView.pinsBinding(for: draft, mock: sandboxMock)
        binding.wrappedValue = [
            MiniBoxVisualPin(id: "A-2", number: 2, variantID: "A", xPct: 20, yPct: 30, viewportX: 160, viewportY: 150, note: "Keep two"),
            MiniBoxVisualPin(id: "A-3", number: 3, variantID: "A", xPct: 60, yPct: 40, viewportX: 480, viewportY: 200, note: "Keep three"),
        ]
        #expect(draft.visualPins.map(\.number) == [2, 3])
    }

    @Test("Ultrawide multi-monitor cohesive diptych keeps Leitura and Lente top-aligned with 12pt gutter and supports >1120pt maximize")
    func ultrawideCohesiveDiptychAndMaximize() {
        // Exact coordinates of an ultrawide display positioned above a Retina laptop display (negative X origin).
        let ultrawide = CGRect(x: -524, y: 982, width: 2560, height: 1080)
        let stripNearRight = CGRect(x: 1377, y: 1968, width: 532, height: 50)
        let readingSize = CGSize(width: 480, height: 520)
        let lensSize = CGSize(width: 820, height: 580)

        let pair = FluidSpatialLayout.solveReadingAndLensPair(
            anchor: stripNearRight,
            readingSize: readingSize,
            lensSize: lensSize,
            lensKind: .visualMock,
            in: ultrawide
        )
        #expect(pair.lens != nil)
        if let lens = pair.lens {
            #expect(ultrawide.contains(pair.reading))
            #expect(ultrawide.contains(lens))
            #expect(abs(lens.minX - (pair.reading.maxX + FluidSpatialLayout.defaultGutter)) <= 1)
            #expect(abs(pair.reading.maxY - lens.maxY) <= 1)
            #expect(abs(pair.reading.height - lens.height) <= 1)
        }

        // Maximize & maxSize must scale freely with ultrawide monitors (no artificial 1120pt cap).
        let maxReading = FluidSpatialLayout.maxSize(for: .reading, in: ultrawide)
        let maximized = FluidSpatialLayout.maximizedFrame(in: ultrawide)
        #expect(maxReading.width > 2400)
        #expect(maximized.width > 2400)
        #expect(ultrawide.contains(maximized))
    }

    @MainActor
    @Test("Direct chat with Sua IA never silently drops replies on empty model output or archived items")
    func chatDirectNeverDropsSilently() async throws {
        let engine = TickerAILayerEngine(infer: { _, _ in "   " })
        let store = TickerStore()
        let item = try #require(store.post(text: "Arquitetura visual", details: "Diagrama do fluxo 2-way", source: "MiniBox"))
        let draft = store.decisions.draft(for: item)
        _ = store.archive(id: item.id)
        let consent = TickerInferenceConsent(draft: draft, store: store, expectedContext: "")

        await engine.chatDirect("nao entendi bem me explica", about: item, context: "", consent: consent)
        let turns = engine.talks[item.id] ?? []
        #expect(turns.count == 2)
        #expect(turns[0].role == .human)
        #expect(turns[1].role == .agent)
        #expect(!turns[1].text.isEmpty)
    }
}
