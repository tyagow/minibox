import AppKit
import CoreGraphics
import Foundation
import SnapShotTool
import Testing

/// Preview PNGs for visual review: `MINIBOX_PREVIEW_DIR=/tmp/x ./scripts/test.sh --filter SnapshotStudioFX`.
@Suite("SnapShot Studio FX")
struct SnapshotStudioFXTests {
    // MARK: Helpers

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private func context(_ width: Int, _ height: Int) throws -> CGContext {
        try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: Self.sRGB,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        ))
    }

    /// Solid image with optional filled rects, drawn in top-left pixel coordinates.
    private func image(
        _ width: Int, _ height: Int,
        fill: (CGFloat, CGFloat, CGFloat) = (1, 1, 1),
        rects: [(CGRect, (CGFloat, CGFloat, CGFloat))] = []
    ) throws -> CGImage {
        let ctx = try context(width, height)
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(red: fill.0, green: fill.1, blue: fill.2, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (rect, color) in rects {
            ctx.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
            ctx.fill(rect)
        }
        return try #require(ctx.makeImage())
    }

    /// RGBA bytes of one pixel, `y` measured from the top.
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [Int] {
        let ctx = try context(1, 1)
        ctx.setBlendMode(.copy)
        let sample = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        ctx.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
        return (0..<4).map { Int(bytes[$0]) }
    }

    private func luma(_ px: [Int]) -> Int { (px[0] * 299 + px[1] * 587 + px[2] * 114) / 1000 }

    // MARK: Adjustments

    @Test func identityAdjustmentReturnsTheSameImage() throws {
        let source = try image(40, 20, fill: (0.3, 0.6, 0.9))
        let identity = SnapshotImageAdjustments()
        #expect(identity.isIdentity)
        #expect(SnapshotImageAdjustments.apply(identity, to: source) === source)
        // Out-of-range values clamp; a non-default value is never identity.
        #expect(!SnapshotImageAdjustments(grayscale: true).isIdentity)
        #expect(!SnapshotImageAdjustments(invert: true).isIdentity)
        #expect(!SnapshotImageAdjustments(sharpen: 0.4).isIdentity)
        #expect(!SnapshotImageAdjustments(brightness: 9).isIdentity)
        #expect(SnapshotImageAdjustments(sharpen: -3).isIdentity)
    }

    @Test func invertFlipsPixelsAndKeepsGeometry() throws {
        let top = CGRect(x: 0, y: 0, width: 64, height: 16)
        let source = try image(64, 32, fill: (0, 0, 0), rects: [(top, (1, 1, 1))])
        let result = SnapshotImageAdjustments.apply(.init(invert: true), to: source)
        #expect(result.width == 64 && result.height == 32)
        #expect(result.colorSpace?.name == CGColorSpace.sRGB)
        let topPx = try pixel(result, 30, 4)
        let bottomPx = try pixel(result, 30, 28)
        #expect(topPx[0] <= 2 && topPx[1] <= 2 && topPx[2] <= 2 && topPx[3] == 255)
        #expect(bottomPx[0] >= 253 && bottomPx[1] >= 253 && bottomPx[2] >= 253)

        // sRGB working space: mid gray maps to its complement, not a gamma-shifted value.
        let gray = SnapshotImageAdjustments.apply(.init(invert: true), to: try image(8, 8, fill: (0.25, 0.25, 0.25)))
        let grayPx = try pixel(gray, 4, 4)
        #expect(abs(grayPx[0] - 191) <= 3)
    }

    @Test func grayscaleRemovesColor() throws {
        let source = try image(32, 32, fill: (0.95, 0.15, 0.10))
        let result = SnapshotImageAdjustments.apply(.init(grayscale: true), to: source)
        let px = try pixel(result, 16, 16)
        #expect(abs(px[0] - px[1]) <= 3 && abs(px[1] - px[2]) <= 3)
        #expect(px[0] > 20 && px[0] < 235)
        // Saturation 0 behaves like grayscale; grayscale wins over saturation.
        let boosted = SnapshotImageAdjustments.apply(.init(saturation: 2, grayscale: true), to: source)
        let boostedPx = try pixel(boosted, 16, 16)
        #expect(abs(boostedPx[0] - boostedPx[2]) <= 3)
    }

    @Test func contrastBrightnessAndSharpenProduceValidOutput() throws {
        let source = try image(48, 48, fill: (0.7, 0.7, 0.7))
        let contrasted = SnapshotImageAdjustments.apply(.init(contrast: 1.8), to: source)
        #expect(contrasted.width == 48 && contrasted.height == 48)
        #expect(try pixel(contrasted, 24, 24)[0] > (try pixel(source, 24, 24)[0]) + 10)

        let darker = SnapshotImageAdjustments.apply(.init(brightness: -0.3), to: source)
        #expect(try pixel(darker, 24, 24)[0] < (try pixel(source, 24, 24)[0]) - 30)

        let edge = try image(48, 48, fill: (0.2, 0.2, 0.2), rects: [(CGRect(x: 24, y: 0, width: 24, height: 48), (0.8, 0.8, 0.8))])
        let sharpened = SnapshotImageAdjustments.apply(.init(sharpen: 1.5), to: edge)
        #expect(sharpened.width == 48 && sharpened.height == 48)
        // Flat areas stay put, the edge gains overshoot, and the outer ring is not darkened.
        #expect(abs(try pixel(sharpened, 6, 24)[0] - (try pixel(edge, 6, 24)[0])) <= 3)
        #expect(abs(try pixel(sharpened, 0, 0)[0] - (try pixel(edge, 0, 0)[0])) <= 3)
        #expect(try pixel(sharpened, 24, 24)[0] > (try pixel(edge, 24, 24)[0]))
    }

    // MARK: Spotlight

    @Test func spotlightDimsOutsideFocusAndKeepsFocusBright() throws {
        // 200×100 pt display captured at 2x.
        let source = try image(400, 200)
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        let selection = CGRect(x: 20, y: 10, width: 160, height: 80)
        let spotlight = SnapshotSpotlightConfig(focusRects: [CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)])
        let state = SnapshotStudioState(spotlight: spotlight)
        #expect(state.hasActiveEffects)
        let result = try #require(SnapshotStudioCompositor.render(
            sourceImage: source, logicalBounds: bounds, selectionRect: selection, annotations: [], state: state
        ))
        #expect(result.width == 320 && result.height == 160)
        // Focus spans pixels x 80..240, y 40..120 from the top left.
        let inside = try pixel(result, 160, 80)
        #expect(inside.allSatisfy { $0 >= 250 })
        let insideNearEdge = try pixel(result, 90, 50)
        #expect(luma(insideNearEdge) >= 230)
        let outside = try pixel(result, 20, 20)
        #expect(luma(outside) < 115)
        #expect(luma(outside) > 80)
        let belowFocus = try pixel(result, 160, 150)
        #expect(luma(belowFocus) < 115)
    }

    @Test func drawSpotlightUsesTopLeftNormalizedRects() throws {
        let ctx = try context(100, 100)
        ctx.translateBy(x: 0, y: 100)
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        let config = SnapshotSpotlightConfig(
            focusRects: [CGRect(x: 0, y: 0, width: 0.5, height: 0.5)], dimOpacity: 0.8, glowRim: false
        )
        SnapshotStudioCompositor.drawSpotlight(config, in: CGRect(x: 0, y: 0, width: 100, height: 100), ctx: ctx)
        let out = try #require(ctx.makeImage())
        #expect(try pixel(out, 25, 25).allSatisfy { $0 == 255 })
        #expect(luma(try pixel(out, 75, 75)) < 60)
        #expect(luma(try pixel(out, 25, 75)) < 60)

        // Dim opacity clamps to 0.88 and an empty focus list draws nothing.
        let none = SnapshotSpotlightConfig(focusRects: [CGRect(x: 2, y: 2, width: 1, height: 1)])
        #expect(!none.isActive)
        #expect(SnapshotSpotlightConfig.normalizedRect(
            CGRect(x: 60, y: 30, width: 80, height: 40), in: CGRect(x: 20, y: 10, width: 160, height: 80)
        ) == CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
    }

    @Test func overlappingFocusRectsStayLit() throws {
        let source = try image(200, 200)
        let spotlight = SnapshotSpotlightConfig(focusRects: [
            CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5),
            CGRect(x: 0.3, y: 0.3, width: 0.5, height: 0.5)
        ], dimOpacity: 2.0)
        let lit = try #require(SnapshotStudioCompositor.applySpotlight(
            spotlight, to: source, logicalSize: CGSize(width: 100, height: 100)
        ))
        #expect(try pixel(lit, 90, 90).allSatisfy { $0 >= 250 })
        let corner = try pixel(lit, 4, 4)
        // Opacity clamps to 0.88: 255 × 0.12 ≈ 31.
        #expect(abs(luma(corner) - 31) <= 4)
    }

    // MARK: Frame

    @Test func frameDefaultsAreInactive() {
        #expect(!SnapshotStudioFrameConfig().isActive)
        #expect(!SnapshotStudioFrameConfig(title: "   ", caption: "\n").isActive)
        #expect(SnapshotStudioFrameConfig(title: "Release").isActive)
        #expect(SnapshotStudioFrameConfig(showWindowChrome: true).isActive)
        #expect(SnapshotStudioFrameConfig(aspectRatio: .square1x1).isActive)
        #expect(!SnapshotStudioState().hasActiveEffects)
        #expect(SnapshotStudioBackdrop.allCases.count == 7)
        #expect(SnapshotStudioBackdrop.allCases.allSatisfy { !$0.title.isEmpty })
        #expect(SnapshotStudioBackdrop.allCases.filter { $0 != .none }.allSatisfy { $0.gradientStops.count >= 3 })
        #expect(SnapshotAspectRatio.allCases.map(\.title).allSatisfy { !$0.isEmpty })
        #expect(SnapshotAspectRatio.auto.ratio == nil)
    }

    @Test func obsidianBackdropAddsPaddingAndShadow() throws {
        let shot = try image(320, 160)
        let config = SnapshotStudioFrameConfig(backdrop: .obsidian, padding: 44)
        let layout = SnapshotStudioCompositor.frameLayout(config, imageSize: CGSize(width: 320, height: 160), pointScale: 2)
        #expect(layout.canvasSize == CGSize(width: 496, height: 336))
        #expect(layout.cardRect == CGRect(x: 88, y: 88, width: 320, height: 160))
        #expect(layout.imageRect == layout.cardRect)

        let framed = try #require(SnapshotStudioCompositor.applyFrame(config, to: shot, pointScale: 2))
        #expect(framed.width == 496 && framed.height == 336)
        let corner = try pixel(framed, 2, 2)
        #expect(corner[3] == 255 && luma(corner) < 60)
        #expect(try pixel(framed, 248, 168).allSatisfy { $0 >= 250 })
        // The drop shadow falls below the card: darker under it than at the same height off to the side.
        let underCard = try pixel(framed, 248, 248 + 24)
        let besideCard = try pixel(framed, 248, 88 - 24)
        #expect(luma(underCard) < luma(besideCard))
    }

    @Test func lightBackdropShowsAShadowUnderTheCard() throws {
        let shot = try image(200, 100)
        let config = SnapshotStudioFrameConfig(backdrop: .editorial, padding: 120)
        let framed = try #require(SnapshotStudioCompositor.applyFrame(config, to: shot, pointScale: 1))
        #expect(framed.width == 440 && framed.height == 340)
        let under = luma(try pixel(framed, 220, 220 + 18))
        let side = luma(try pixel(framed, 6, 220 + 18))
        #expect(under < side - 10)
        // The rounded corner exposes the backdrop, not the white capture.
        let cardCorner = try pixel(framed, 120, 120)
        #expect(luma(cardCorner) < 250)
    }

    @Test func auroraWithChromeTitleAndCaption() throws {
        let shot = try image(300, 200)
        let config = SnapshotStudioFrameConfig(
            backdrop: .aurora, showWindowChrome: true,
            title: "Novo painel de métricas", caption: "Recorte do dashboard com destaque nas vendas da semana"
        )
        let layout = SnapshotStudioCompositor.frameLayout(config, imageSize: CGSize(width: 300, height: 200), pointScale: 1)
        let title = try #require(layout.titleRect)
        let caption = try #require(layout.captionRect)
        #expect(title.maxY <= caption.minY)
        #expect(caption.maxY < layout.cardRect.minY)
        #expect(layout.imageRect.minY - layout.cardRect.minY == 28)
        #expect(layout.cardRect.height == 228)

        let framed = try #require(SnapshotStudioCompositor.applyFrame(config, to: shot, pointScale: 1))
        #expect(CGFloat(framed.width) == layout.canvasSize.width)
        #expect(CGFloat(framed.height) == layout.canvasSize.height)
        // Red traffic light sits in the window bar.
        let light = try pixel(framed, Int(layout.cardRect.minX) + 20, Int(layout.cardRect.minY) + 14)
        #expect(light[0] > 200 && light[1] < 140)
        // The title draws some light pixels inside its rect over the dark gradient.
        var bright = 0
        for x in stride(from: Int(title.minX), to: Int(title.maxX), by: 2) {
            if luma(try pixel(framed, x, Int(title.midY))) > 200 { bright += 1 }
        }
        #expect(bright > 5)
    }

    @Test func aspectRatiosAreEnforced() throws {
        let shot = try image(300, 120)
        for (aspect, ratio) in [(SnapshotAspectRatio.widescreen16x9, 16.0 / 9.0), (.square1x1, 1.0),
                                (.vertical9x16, 9.0 / 16.0), (.classic4x3, 4.0 / 3.0)] {
            let config = SnapshotStudioFrameConfig(backdrop: .ocean, aspectRatio: aspect)
            let framed = try #require(SnapshotStudioCompositor.applyFrame(config, to: shot, pointScale: 2))
            let actual = Double(framed.width) / Double(framed.height)
            #expect(abs(actual - ratio) < 0.01, "\(aspect)")
            // Never crops: the image still fits with its padding.
            #expect(framed.width >= 300 + 176 && framed.height >= 120 + 176)
            let layout = SnapshotStudioCompositor.frameLayout(config, imageSize: CGSize(width: 300, height: 120), pointScale: 2)
            #expect(abs(layout.cardRect.midX - layout.canvasSize.width / 2) <= 1)
            #expect(abs(layout.cardRect.midY - layout.canvasSize.height / 2) <= 1)
        }
    }

    @Test func noBackdropKeepsTransparentPadding() throws {
        let shot = try image(100, 60)
        let config = SnapshotStudioFrameConfig(showWindowChrome: true)
        let framed = try #require(SnapshotStudioCompositor.applyFrame(config, to: shot, pointScale: 1))
        #expect(framed.width == 188 && framed.height == 176)
        #expect(try pixel(framed, 1, 1)[3] == 0)
        #expect(SnapshotStudioCompositor.applyFrame(
            SnapshotStudioFrameConfig(backdrop: .slate, padding: 9000), to: shot, pointScale: 2
        ) == nil)
    }

    // MARK: Override image

    @Test func overridePreservesRedactionsAndUntintedInkAboveEffects() throws {
        let source = try image(400, 200)
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        let selection = CGRect(x: 20, y: 10, width: 160, height: 80)
        let marker = Annotation(kind: .rectangle(rect: CGRect(x: 30, y: 20, width: 20, height: 20), filled: true),
                                color: .blue, strokeWidth: 2)
        let override = try image(320, 160, fill: (0.9, 0.1, 0.1),
                                 rects: [(CGRect(x: 120, y: 60, width: 20, height: 40), (1, 1, 1))])
        let redaction = Annotation(kind: .pixelate(rect: CGRect(x: 80, y: 40, width: 20, height: 20), blockSize: 20),
                                   color: .black, strokeWidth: 2)

        var state = SnapshotStudioState(overrideImage: override)
        #expect(state.usesOverrideImage && state.hasActiveEffects)
        state.adjustments = .init(contrast: 1.2, grayscale: true)
        state.spotlight = .init(focusRects: [CGRect(x: 0.7, y: 0.6, width: 0.2, height: 0.2)], dimOpacity: 0.7)
        let replaced = try #require(SnapshotStudioCompositor.render(
            sourceImage: source, logicalBounds: bounds, selectionRect: selection, annotations: [marker, redaction], state: state
        ))
        let blue = try pixel(replaced, 40, 40)
        #expect(blue[2] > 200 && blue[0] < 40)
        let left = try pixel(replaced, 125, 80)
        let right = try pixel(replaced, 155, 80)
        #expect(left == right)
        #expect(abs(left[0] - left[1]) < 3)
        state.adjustments = .init()
        state.spotlight = nil

        state.showOriginalComparison = true
        #expect(!state.usesOverrideImage && !state.hasActiveEffects)
        let original = try #require(SnapshotStudioCompositor.render(
            sourceImage: source, logicalBounds: bounds, selectionRect: selection, annotations: [marker], state: state
        ))
        #expect(original.width == 320 && original.height == 160)
        // Annotation at (30,20) pt → (10,10) pt inside the selection → pixels 20..60.
        let annotated = try pixel(original, 40, 40)
        #expect(annotated[2] > 200 && annotated[0] < 40)
        #expect(try pixel(original, 200, 120).allSatisfy { $0 >= 250 })

        // Effects stack on the override, and clearing it falls back to the composite.
        state.showOriginalComparison = false
        state.adjustments.invert = true
        let inverted = try #require(SnapshotStudioCompositor.render(
            sourceImage: source, logicalBounds: bounds, selectionRect: selection, annotations: [], state: state
        ))
        let px = try pixel(inverted, 10, 10)
        #expect(px[0] < 40 && px[1] > 210)
        state.overrideImage = nil
        state.adjustments = .init()
        #expect(!state.hasActiveEffects)
    }

    @Test func studioUndoRestoresBothHistoryStacksAndBoundsPreviewMemory() throws {
        var history = AnnotationHistory()
        let mark = Annotation(kind: .line(start: .zero, end: CGPoint(x: 5, y: 5)), color: .blue, strokeWidth: 2)
        history.commit { $0.append(mark) }
        history.clear()
        history.undo()
        let before = history.snapshot()
        history.clear()
        history.restore(before)
        #expect(history.items == [mark] && history.canUndo && history.canRedo)
        history.redo()
        #expect(history.items.isEmpty)
        let source = try image(1440, 900)
        let preview = StudioArtifactPreview(kind: "image", title: "Prévia", image: source, isFramePreview: true)
        #expect(preview.isFramePreview && preview.image?.width == 720 && preview.image?.height == 450)
        let generated = StudioArtifactPreview(kind: "image", title: "Gerada", image: source)
        #expect(!generated.isFramePreview && generated.image === source)
    }

    @Test func stateEqualityComparesOverrideIdentity() throws {
        let a = try image(4, 4)
        let b = try image(4, 4)
        #expect(SnapshotStudioState(overrideImage: a) == SnapshotStudioState(overrideImage: a))
        #expect(SnapshotStudioState(overrideImage: a) != SnapshotStudioState(overrideImage: b))
        #expect(SnapshotStudioState() != SnapshotStudioState(showOriginalComparison: true))
    }

    @Test func configsRoundTripThroughJSON() throws {
        let frame = SnapshotStudioFrameConfig(backdrop: .sunset, padding: 30, cornerRadius: 8, showWindowChrome: true,
                                              title: "Título", caption: nil, aspectRatio: .vertical9x16)
        let spotlight = SnapshotSpotlightConfig(focusRects: [CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)],
                                                dimOpacity: 0.5, cornerRadius: 6, glowRim: false)
        let adjustments = SnapshotImageAdjustments(brightness: 0.1, contrast: 1.2, saturation: 0.8,
                                                   sharpen: 0.4, grayscale: true, invert: false)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        #expect(try decoder.decode(SnapshotStudioFrameConfig.self, from: encoder.encode(frame)) == frame)
        #expect(try decoder.decode(SnapshotSpotlightConfig.self, from: encoder.encode(spotlight)) == spotlight)
        #expect(try decoder.decode(SnapshotImageAdjustments.self, from: encoder.encode(adjustments)) == adjustments)
    }

    @Test func fullPipelineStacksEveryEffect() throws {
        let source = try image(400, 200, fill: (0.1, 0.1, 0.12))
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        let state = SnapshotStudioState(
            adjustments: .init(contrast: 1.2),
            spotlight: .init(focusRects: [CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.4)]),
            frame: .init(backdrop: .obsidian, showWindowChrome: true, title: "Studio", aspectRatio: .widescreen16x9)
        )
        let result = try #require(SnapshotStudioCompositor.render(
            sourceImage: source, logicalBounds: bounds, selectionRect: bounds, annotations: [], state: state
        ))
        #expect(abs(Double(result.width) / Double(result.height) - 16.0 / 9.0) < 0.01)
        #expect(SnapshotStudioCompositor.render(
            sourceImage: source, logicalBounds: bounds, selectionRect: CGRect(x: 500, y: 0, width: 10, height: 10),
            annotations: [], state: state
        ) == nil)
    }

    // MARK: Preview

    /// Writes review pictures. Runs only with `MINIBOX_PREVIEW_DIR` set.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] != nil))
    func writePreviewPNGs() throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = try sampleScreen()
        let bounds = CGRect(x: 0, y: 0, width: 480, height: 300)
        let selection = CGRect(x: 0, y: 0, width: 480, height: 300)
        let arrow = Annotation(kind: .arrow(start: CGPoint(x: 400, y: 260), end: CGPoint(x: 300, y: 190)),
                               color: .crimson, strokeWidth: 4)
        let cases: [(String, SnapshotStudioState)] = [
            ("studio-obsidian-chrome", SnapshotStudioState(
                frame: .init(backdrop: .obsidian, showWindowChrome: true, title: "Painel de vendas",
                             caption: "Semana 50 · comparação com a semana anterior")
            )),
            ("studio-aurora-spotlight-16x9", SnapshotStudioState(
                spotlight: .init(focusRects: [CGRect(x: 0.52, y: 0.42, width: 0.42, height: 0.42)]),
                frame: .init(backdrop: .aurora, title: "Onde olhar", aspectRatio: .widescreen16x9)
            )),
            ("studio-editorial-square", SnapshotStudioState(
                frame: .init(backdrop: .editorial, showWindowChrome: true, title: "Editorial",
                             caption: "Fundo claro com texto escuro", aspectRatio: .square1x1)
            )),
            ("studio-sunset-adjusted", SnapshotStudioState(
                adjustments: .init(contrast: 1.3, saturation: 1.6, sharpen: 0.8),
                frame: .init(backdrop: .sunset, aspectRatio: .classic4x3)
            )),
            ("studio-ocean-vertical", SnapshotStudioState(
                frame: .init(backdrop: .ocean, showWindowChrome: true, caption: "Vertical 9:16", aspectRatio: .vertical9x16)
            )),
            ("studio-slate-grayscale", SnapshotStudioState(
                adjustments: .init(grayscale: true),
                spotlight: .init(focusRects: [CGRect(x: 0.05, y: 0.08, width: 0.3, height: 0.16),
                                              CGRect(x: 0.2, y: 0.14, width: 0.3, height: 0.2)]),
                frame: .init(backdrop: .slate)
            ))
        ]
        for (name, state) in cases {
            let rendered = try #require(SnapshotStudioCompositor.render(
                sourceImage: source, logicalBounds: bounds, selectionRect: selection, annotations: [arrow], state: state
            ))
            let data = try #require(AnnotationRenderer.pngData(from: rendered))
            try data.write(to: folder.appendingPathComponent("\(name).png"))
        }
    }

    /// A fake 480×300 pt app screen at 2x: sidebar, cards and a bar chart.
    private func sampleScreen() throws -> CGImage {
        let ctx = try context(960, 600)
        ctx.translateBy(x: 0, y: 600)
        ctx.scaleBy(x: 2, y: -2)
        ctx.setFillColor(red: 0.96, green: 0.97, blue: 0.98, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 480, height: 300))
        ctx.setFillColor(red: 0.12, green: 0.14, blue: 0.18, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 110, height: 300))
        for row in 0..<6 {
            ctx.setFillColor(gray: row == 1 ? 0.9 : 0.45, alpha: 1)
            ctx.fill(CGRect(x: 16, y: 24 + CGFloat(row) * 26, width: row == 1 ? 72 : 60, height: 8))
        }
        let cards: [(CGFloat, (CGFloat, CGFloat, CGFloat))] = [(126, (0.20, 0.50, 0.98)), (246, (0.16, 0.74, 0.44)),
                                                               (366, (0.98, 0.58, 0.18))]
        for (x, color) in cards {
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: 20, width: 100, height: 64), cornerWidth: 8,
                               cornerHeight: 8, transform: nil))
            ctx.fillPath()
            ctx.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
            ctx.fill(CGRect(x: x + 12, y: 34, width: 40, height: 10))
            ctx.setFillColor(gray: 0.8, alpha: 1)
            ctx.fill(CGRect(x: x + 12, y: 54, width: 70, height: 6))
        }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 126, y: 100, width: 340, height: 186), cornerWidth: 10,
                           cornerHeight: 10, transform: nil))
        ctx.fillPath()
        let bars: [CGFloat] = [60, 90, 70, 120, 100, 150, 130, 160]
        for (index, value) in bars.enumerated() {
            ctx.setFillColor(red: 0.30, green: 0.42 + CGFloat(index) * 0.05, blue: 0.95, alpha: 1)
            ctx.fill(CGRect(x: 150 + CGFloat(index) * 38, y: 270 - value, width: 24, height: value))
        }
        return try #require(ctx.makeImage())
    }
}
