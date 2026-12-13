import AppKit
import CoreGraphics
import Foundation
@testable import SnapShotTool
import SwiftUI
import Testing

@MainActor
@Suite("Snapshot Toolbar, Instant Tooltips & Inline IA Deck")
struct SnapshotToolbarRenderTests {

    private func makeDummyImage() -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil, width: 240, height: 120,
            bitsPerComponent: 8, bytesPerRow: 0, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 0.14, green: 0.16, blue: 0.22, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 120))
        return ctx.makeImage()!
    }

    @Test("Toolbar renders instant Obsidian hover tooltip above the bar with Vision count")
    func toolbarWithHoverTooltipRenders() async throws {
        let state = CaptureToolbarState()
        state.activeTool = .pen
        state.smartGeometryEnabled = true
        state.visionElementCount = 12
        state.hoveredTooltip = CaptureHoverTooltip(
            "Caneta",
            keycap: "P",
            detail: "Traço smooth + converte formas automaticamente (segure Ctrl p/ livre)"
        )

        let img = try await SnapshotStudioChatViewTests.renderPNG(VStack(spacing: 10) {
            if let tip = state.hoveredTooltip { CaptureTooltipPill(tip: tip) }
            FloatingToolbarView(state: state, compact: false)
        }, name: "snapshot-toolbar-hover-tooltip")
        #expect(img.width >= 1000)
        #expect(img.height >= 200)
    }

    @Test("Toolbar Estúdio IA toggle activates cleanly and Studio Rail renders all frontier tools")
    func inlineStudioRailRenders() async throws {
        let state = CaptureToolbarState()
        state.isAIDeckOpen = true
        state.smartGeometryEnabled = true
        state.visionElementCount = 9
        state.hasGhostReference = true
        state.stepBadgeCount = 3
        state.stitchedCount = 1
        state.relocationCount = 1
        state.hoveredTooltip = CaptureHoverTooltip(
            "Estúdio IA ao vivo",
            keycap: "K",
            detail: "Chat com voz + seletor de provider para editar, anotar, criar imagens e usar superpoderes"
        )

        let barImg = try await SnapshotStudioChatViewTests.renderPNG(FloatingToolbarView(state: state, compact: false), name: "snapshot-toolbar-studio-active")
        #expect(barImg.width >= 1000)
        #expect(barImg.height < 300)
        #expect(state.metadata == "9 elementos · 1 costura · 1 movido")
        state.hoveredTooltip = nil
        let resting = NSHostingView(rootView: FloatingToolbarView(state: state, compact: false))
        #expect(resting.fittingSize.height < 85)

        let rail = SnapshotStudioRailState()
        rail.visionElementCount = 9
        rail.stepBadgeCount = 3
        rail.stitchedCount = 1
        rail.relocationCount = 1
        rail.hasGhostReference = true
        let railImg = try await SnapshotStudioChatViewTests.renderPNG(SnapshotStudioChatView(state: rail), name: "snapshot-studio-rail-live")
        #expect(railImg.width >= 600)
        #expect(railImg.height >= 600)
    }

    @Test func studioAvoidsToolbarAndReservesFourthSegment() {
        for size in [CGSize(width: 2560, height: 1080), CGSize(width: 1512, height: 982), CGSize(width: 1080, height: 1920)] {
            let bounds = CGRect(origin: .zero, size: size)
            let bar = CaptureCanvasView.toolbarFrame(size: CGSize(width: 896, height: 78), selection: bounds, bounds: bounds)
            let rail = CaptureCanvasView.studioRailFrame(selection: bounds, toolbar: bar, bounds: bounds)
            #expect(bounds.contains(rail) && !rail.intersects(bar))
            #expect(rail.height == 740)
        }
        #expect(CaptureOverlayController.canStage(2))
        #expect(!CaptureOverlayController.canStage(3))
    }

    @Test func canvasSessionAndStudioActions() async throws {
        _ = NSApplication.shared
        let bounds = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let screen = try #require(NSScreen.main)
        let display = CapturedDisplay(screen: screen, displayID: 1, image: makeDummyImage(), scaleFactor: 1)
        let canvas = CaptureCanvasView(frame: bounds, capturedDisplay: display)
        let controller = CaptureOverlayController()
        canvas.delegate = controller
        let panel = OverlayPanel(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = canvas
        defer { panel.contentView = nil; panel.close() }
        let rail = canvas.studioRailState
        canvas.toolbarState.isAIDeckOpen = true
        let sel = bounds.insetBy(dx: 56, dy: 40)
        canvas.selectionRect = sel
        let handle = CGPoint(x: sel.maxX, y: sel.midY)
        let hit = try #require(canvas.hitTest(canvas.convert(handle, to: canvas.superview)))
        #expect(hit !== canvas && hit.isDescendant(of: canvas))
        rail.isEditingPrompt = true
        panel.cancelOperation(nil)
        #expect(!canvas.toolbarState.isAIDeckOpen && !rail.isEditingPrompt)
        canvas.toolbarState.tickerDraft = SnapShotTickerDraft(image: display.image) {}
        panel.cancelOperation(nil)
        #expect(canvas.toolbarState.tickerDraft == nil)

        await Task.yield()
        let generation = canvas.sessionGeneration
        canvas.applyStudioPlan(.init(replyPTBR: "", actions: [.export(target: "radar")]),
                               elements: [], selectionRect: sel, providerTag: "Test")
        #expect(rail.messages.last?.proposedExport == "radar" && canvas.toolbarState.tickerDraft == nil)
        rail.onSendPrompt?("preto e branco")
        let first = try #require(rail.messages.last?.id)
        #expect(rail.hasStudioFX)
        rail.onResetStudioFX?()
        let reset = try #require(rail.messages.last?.id)
        #expect(!rail.hasStudioFX)
        rail.onUndoTurn?(first)
        #expect(!rail.hasStudioFX)
        rail.onUndoTurn?(reset)
        #expect(rail.hasStudioFX && !rail.messages.contains(where: \.canUndo))
        // Draw only the canvas. Rasterizing every hosted control here duplicates the PNG tests.
        let surface = try #require(CGContext(data: nil, width: 240, height: 156, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        func drawCanvas() {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: surface, flipped: true)
            canvas.draw(bounds)
        }
        drawCanvas()
        let preview = try #require(canvas.liveStudioComposite)
        #expect(canvas.exportSelectionImage()?.0 === preview)
        let revision = canvas.selectionRevision
        canvas.selectionRect = sel.insetBy(dx: 150, dy: 100)
        #expect(!canvas.isCurrent(generation, revision) && canvas.liveStudioComposite == nil)
        drawCanvas()
        let resized = try #require(canvas.liveStudioComposite)
        #expect(resized.width != preview.width && canvas.exportSelectionImage()?.0 === resized)
        rail.onStitchAdd?()
        #expect(canvas.selectionRect == nil && !rail.hasStudioFX && rail.messages.isEmpty)
        let current = canvas.sessionGeneration
        canvas.teardown()
        #expect(canvas.delegate == nil && canvas.sessionGeneration > current && rail.voice.state == .idle)
    }

    @Test("Inline Radar composer renders inside the overlay without AppKit sheet z-order trap")
    func inlineRadarComposerRenders() async throws {
        let state = CaptureToolbarState()
        state.tickerDraft = SnapShotTickerDraft(
            image: makeDummyImage(),
            initialText: "**Origem:** Chrome\n### Trecho destacado\n- Botão Salvar desalinhado em 12 pt",
            titleOverride: "Revisão visual"
        ) {}

        let img = try await SnapshotStudioChatViewTests.renderPNG(FloatingToolbarView(state: state, compact: false), name: "snapshot-toolbar-radar-composer")
        #expect(img.width >= 1000)
        #expect(img.height >= 450)
    }
}
