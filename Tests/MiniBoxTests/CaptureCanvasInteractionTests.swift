import AppKit
import CoreGraphics
import Testing
@testable import SnapShotTool

@MainActor
@Suite("SnapShot Overlay Drawing vs Window/Selection Movement")
struct CaptureCanvasInteractionTests {
    private static func makeCanvas(size: CGSize = CGSize(width: 1200, height: 800)) throws -> (OverlayPanel, CaptureCanvasView) {
        _ = NSApplication.shared
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.12, green: 0.14, blue: 0.18, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        let image = try #require(ctx.makeImage())
        let screen = try #require(NSScreen.main ?? NSScreen.screens.first)
        let display = CapturedDisplay(screen: screen, displayID: 1, image: image, scaleFactor: 1)

        let bounds = CGRect(origin: .zero, size: size)
        let panel = OverlayPanel(
            contentRect: bounds,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        let canvas = CaptureCanvasView(frame: bounds, capturedDisplay: display, preselectFullScreen: false)
        panel.contentView = canvas
        return (panel, canvas)
    }

    private static func mouseEvent(
        type: NSEvent.EventType,
        canvasPoint: CGPoint,
        in canvas: CaptureCanvasView,
        panel: NSWindow,
        modifiers: NSEvent.ModifierFlags = []
    ) throws -> NSEvent {
        let winPt = canvas.convert(canvasPoint, to: nil)
        return try #require(NSEvent.mouseEvent(
            with: type,
            location: winPt,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
    }

    private static func drag(
        from start: CGPoint,
        to end: CGPoint,
        in canvas: CaptureCanvasView,
        panel: NSWindow,
        modifiers: NSEvent.ModifierFlags = []
    ) throws {
        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        canvas.mouseDown(with: try mouseEvent(type: .leftMouseDown, canvasPoint: start, in: canvas, panel: panel, modifiers: modifiers))
        canvas.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, canvasPoint: mid, in: canvas, panel: panel, modifiers: modifiers))
        canvas.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, canvasPoint: end, in: canvas, panel: panel, modifiers: modifiers))
        canvas.mouseUp(with: try mouseEvent(type: .leftMouseUp, canvasPoint: end, in: canvas, panel: panel, modifiers: modifiers))
    }

    @Test("Overlay panel and canvas lock window dragging off")
    func overlayNeverMovesWindow() throws {
        let (panel, canvas) = try Self.makeCanvas()
        defer { panel.contentView = nil; panel.close() }

        #expect(!panel.isMovable)
        #expect(!panel.isMovableByWindowBackground)
        #expect(!canvas.mouseDownCanMoveWindow)
    }

    @Test("Dragging inside selection with arrow or pen draws and never moves selection or panel")
    func drawingInsideSelectionDoesNotMoveSelection() throws {
        let (panel, canvas) = try Self.makeCanvas()
        defer { panel.contentView = nil; panel.close() }

        let initialFrame = panel.frame
        let selection = CGRect(x: 120, y: 100, width: 700, height: 500)
        canvas.selectionRect = selection

        // Default tool (.arrow) must draw, not move selection
        #expect(canvas.toolbarState.activeTool == .arrow)
        try Self.drag(from: CGPoint(x: 220, y: 220), to: CGPoint(x: 420, y: 340), in: canvas, panel: panel)
        #expect(canvas.selectionRect == selection)
        #expect(panel.frame == initialFrame)
        #expect(canvas.toolbarState.annotationCount == 1)

        // Pen tool with residual ⌘⇧ modifiers (from ⌘⇧X) must STILL draw, never hijack into relocate
        canvas.toolbarState.activeTool = .pen
        try Self.drag(
            from: CGPoint(x: 260, y: 260),
            to: CGPoint(x: 520, y: 420),
            in: canvas,
            panel: panel,
            modifiers: [.command, .shift]
        )
        #expect(canvas.selectionRect == selection)
        #expect(canvas.toolbarState.relocationCount == 0)
        #expect(canvas.toolbarState.annotationCount >= 2)
    }

    @Test("Select tool moves selection only when explicitly chosen, and switching back to rectangle draws cleanly")
    func selectMovesOnlyWhenChosen() throws {
        let (panel, canvas) = try Self.makeCanvas()
        defer { panel.contentView = nil; panel.close() }

        let initialSelection = CGRect(x: 150, y: 120, width: 500, height: 360)
        canvas.selectionRect = initialSelection

        canvas.toolbarState.activeTool = .select
        try Self.drag(from: CGPoint(x: 350, y: 280), to: CGPoint(x: 430, y: 340), in: canvas, panel: panel)
        #expect(canvas.selectionRect != initialSelection)
        let movedSelection = try #require(canvas.selectionRect)

        canvas.toolbarState.activeTool = .rectangle
        let start = CGPoint(x: movedSelection.minX + 60, y: movedSelection.minY + 60)
        let end = CGPoint(x: movedSelection.minX + 220, y: movedSelection.minY + 180)
        try Self.drag(from: start, to: end, in: canvas, panel: panel)
        #expect(canvas.selectionRect == movedSelection)
        #expect(canvas.toolbarState.annotationCount == 1)
    }
}
