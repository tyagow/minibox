import CoreGraphics
import Foundation
import SnapShotTool
import Testing

@Suite("SnapShot Frontier Visual")
struct SnapshotFrontierVisualTests {
    private func context(_ width: Int, _ height: Int) throws -> CGContext {
        try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        ))
    }

    private func image(_ width: Int, _ height: Int, white: [CGRect] = []) throws -> CGImage {
        let ctx = try context(width, height)
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(gray: 1, alpha: 1)
        for rect in white { ctx.fill(rect) }
        return try #require(ctx.makeImage())
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let ctx = try context(1, 1)
        let sample = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        ctx.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: bytes, count: 4))
    }

    @Test func stripUsesNativePixelsAndMinimumWaste() throws {
        let top = CGRect(x: 0, y: 0, width: 120, height: 12)
        let a = CaptureStripSegment(image: try image(120, 60, white: [top]), sourceAppName: "Terminal",
                                    capturedSizePt: CGSize(width: 60, height: 30))
        let b = CaptureStripSegment(image: try image(120, 40), capturedSizePt: CGSize(width: 120, height: 40))
        let result = try #require(CaptureStripCompositor.compose([a, b], spacing: 7, padding: 3))
        #expect(result.layoutUsed == .vertical)
        #expect(result.image.width == 126 && result.image.height == 113)
        #expect(result.segmentFrames == [CGRect(x: 3, y: 3, width: 120, height: 60),
                                         CGRect(x: 3, y: 70, width: 120, height: 40)])
        #expect(!result.segmentFrames[0].intersects(result.segmentFrames[1]))
        #expect(try pixel(result.image, 105, 5) == [255, 255, 255, 255])
        #expect(try pixel(result.image, 105, 15) == [0, 0, 0, 255])
        #expect(try pixel(result.image, 0, 0) == [15, 17, 21, 255])
        let sizes = [CGSize(width: 10, height: 30), CGSize(width: 50, height: 30)]
        #expect(CaptureStripCompositor.chooseLayout(for: sizes) == .horizontal)
        let row = try #require(CaptureStripCompositor.compose([a, b, a, b, a], layout: .horizontal))
        #expect(row.segmentCount == 4)
        #expect(row.image.width == 540 && row.image.height == 84)
        let single = try #require(CaptureStripCompositor.compose([a]))
        #expect(single.image === a.image)
        #expect(single.segmentFrames == [CGRect(x: 0, y: 0, width: 120, height: 60)])
        #expect(CaptureStripCompositor.compose([]) == nil)
    }

    @Test func diffCountsPixelsAndClustersTightTopLeftBounds() throws {
        let base = try image(80, 64)
        let same = CaptureDiffEngine.analyze(reference: base, current: try image(80, 64))
        #expect(same.compatibleGeometry && same.changedPixelRatio == 0)
        #expect(same.changedRegions.isEmpty)
        let box = CGRect(x: 13, y: 7, width: 16, height: 12)
        let corner = CGRect(x: 79, y: 63, width: 1, height: 1)
        let current = try image(80, 64, white: [box, corner])
        let diff = CaptureDiffEngine.analyze(reference: base, current: current, gridCellSize: 8)
        #expect(diff.changedPixelRatio == 193.0 / 5120)
        #expect(diff.changedRegions == [box, corner])
        #expect(diff.regions.map(\.changedPixels) == [192, 1])
        #expect(diff.regions.first?.normalizedRect == CGRect(x: 0.1625, y: 0.109375, width: 0.2, height: 0.1875))
        let tolerated = CaptureDiffEngine.analyze(reference: base, current: current, channelTolerance: 255)
        #expect(tolerated.changedPixelRatio == 0)
    }

    @Test func diffRejectsIncompatibleGeometry() throws {
        let base = try image(80, 64)
        let other = try image(64, 80)
        let report = CaptureDiffEngine.analyze(reference: base, current: other)
        #expect(!report.compatibleGeometry)
        #expect(report.changedPixelRatio == nil && report.changedRegions.isEmpty)
        #expect(!report.summaryPTBR.contains("%"))
        #expect(CaptureDiffEngine.renderSplitCurtain(reference: base, current: other, splitFraction: 0.5) == nil)
    }

    @Test func curtainShowsBothSidesAndTopLeftHighlights() throws {
        let base = try image(80, 64)
        let current = try image(80, 64, white: [CGRect(x: 0, y: 0, width: 80, height: 64)])
        let curtain = try #require(CaptureDiffEngine.renderSplitCurtain(
            reference: base, current: current, splitFraction: 0.25,
            highlightRegions: [CGRect(x: 4, y: 5, width: 10, height: 10)]
        ))
        #expect(curtain.width == 80 && curtain.height == 64)
        #expect(try pixel(curtain, 10, 30) == [0, 0, 0, 255])
        #expect(try pixel(curtain, 30, 30) == [255, 255, 255, 255])
        #expect(try pixel(curtain, 4, 5)[0] == 255)
        #expect(try pixel(curtain, 19, 30)[2] == 255)
        #expect(try pixel(curtain, 20, 30)[2] < 128)
    }

    @Test @MainActor func referenceStoreRotatesCaptureMetadata() throws {
        let store = SnapshotReferenceStore()
        let source = try image(16, 16)
        let rect = CGRect(x: 12, y: 24, width: 8, height: 8)
        for id: CGDirectDisplayID in [1, 2, 3] { store.record(image: source, sourceRect: rect, displayID: id) }
        #expect(store.latest?.image === source)
        #expect(store.latest?.sourceRect == rect)
        #expect(store.latest?.displayID == 3 && store.previous?.displayID == 2)
        store.clear()
        #expect(store.latest == nil && store.previous == nil)
    }

    @Test func relocationInstructionAndMarkdownUseMeasuredPoints() {
        let rect = CGRect(x: 120, y: 340, width: 132, height: 36)
        let move = VisualRelocationProposal(sourceRect: rect, targetRect: rect.offsetBy(dx: -24, dy: 8),
                                            elementLabel: "Continuar", alignmentHint: "Alinhar à borda esquerda")
        #expect(move.deltaX == -24 && move.deltaY == 8)
        #expect(move.instructionPTBR == "Mover \"Continuar\": Δx -24 pt, Δy +8 pt (origem 120×340 → destino 96×348 · 132×36 pt) · Alinhar à borda esquerda")
        let fine = VisualRelocationProposal(sourceRect: rect, targetRect: rect.offsetBy(dx: -0.3, dy: 1.7))
        #expect(fine.deltaX == -0.5 && fine.deltaY == 1.5)
        let markdown = CaptureRelocationRenderer.buildAgentMarkdown(for: [move, fine])
        #expect(markdown.contains("1. \(move.instructionPTBR)\n2. Mover elemento: Δx -0,5 pt, Δy +1,5 pt"))
        #expect(!markdown.contains("CSS") && !markdown.contains("px"))
    }

    @Test func relocationDrawsUprightRetinaGhostAndArrow() throws {
        let bounds = CGRect(x: 10, y: 20, width: 240, height: 140)
        let rect = CGRect(x: 20, y: 60, width: 40, height: 40)
        let move = VisualRelocationProposal(sourceRect: rect, targetRect: rect.offsetBy(dx: 120, dy: 0))
        let source = try image(480, 280, white: [CGRect(x: 20, y: 80, width: 80, height: 40)])
        let ctx = try context(480, 280)
        ctx.translateBy(x: 0, y: 280)
        ctx.scaleBy(x: 2, y: -2)
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
        CaptureRelocationRenderer.draw(move, sourceImage: source, logicalBounds: bounds, in: ctx)
        let rendered = try #require(ctx.makeImage())
        let top = try pixel(rendered, 325, 90)
        #expect((208...210).contains(top[3]) && top[0] == top[3])
        #expect(try pixel(rendered, 325, 150)[0] == 0)
        #expect(try pixel(rendered, 180, 120)[1] > 200)
        #expect(try pixel(rendered, 260, 90)[1] > 200)
        #expect(try pixel(rendered, 420, 240)[3] == 0)
    }
}
