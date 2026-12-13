import AppKit
import CoreGraphics
import CoreImage
import Foundation
import SwiftUI

// MARK: - Image adjustments

/// Non-destructive tone adjustments, applied before drawing annotations.
/// Every value is clamped to its documented range when applied.
public struct SnapshotImageAdjustments: Codable, Equatable, Sendable {
    public static let brightnessRange: ClosedRange<Double> = -0.5...0.5
    public static let contrastRange: ClosedRange<Double> = 0.5...1.8
    public static let saturationRange: ClosedRange<Double> = 0.0...2.0
    public static let sharpenRange: ClosedRange<Double> = 0.0...1.5

    public var brightness: Double
    public var contrast: Double
    public var saturation: Double
    public var sharpen: Double
    public var grayscale: Bool
    public var invert: Bool

    public init(
        brightness: Double = 0,
        contrast: Double = 1.0,
        saturation: Double = 1.0,
        sharpen: Double = 0.0,
        grayscale: Bool = false,
        invert: Bool = false
    ) {
        self.brightness = brightness
        self.contrast = contrast
        self.saturation = saturation
        self.sharpen = sharpen
        self.grayscale = grayscale
        self.invert = invert
    }

    /// True when applying these adjustments would leave every pixel unchanged.
    public var isIdentity: Bool {
        abs(clampedBrightness) < 0.0001
            && abs(clampedContrast - 1) < 0.0001
            && (grayscale ? false : abs(clampedSaturation - 1) < 0.0001)
            && clampedSharpen < 0.0001
            && !invert
    }

    var clampedBrightness: Double { brightness.clamped(to: Self.brightnessRange) }
    var clampedContrast: Double { contrast.clamped(to: Self.contrastRange) }
    var clampedSaturation: Double { saturation.clamped(to: Self.saturationRange) }
    var clampedSharpen: Double { sharpen.clamped(to: Self.sharpenRange) }

    /// Applies the adjustments with CoreImage. The result keeps the pixel size and color space
    /// of `image`; an identity adjustment returns `image` itself.
    public static func apply(_ adjustments: SnapshotImageAdjustments, to image: CGImage) -> CGImage {
        guard !adjustments.isIdentity else { return image }
        let input = CIImage(cgImage: image)
        let extent = input.extent
        var output = input

        let saturation = adjustments.grayscale ? 0 : adjustments.clampedSaturation
        if abs(adjustments.clampedBrightness) >= 0.0001
            || abs(adjustments.clampedContrast - 1) >= 0.0001
            || abs(saturation - 1) >= 0.0001,
           let controls = CIFilter(name: "CIColorControls") {
            controls.setValue(output, forKey: kCIInputImageKey)
            controls.setValue(adjustments.clampedBrightness, forKey: kCIInputBrightnessKey)
            controls.setValue(adjustments.clampedContrast, forKey: kCIInputContrastKey)
            controls.setValue(saturation, forKey: kCIInputSaturationKey)
            if let result = controls.outputImage { output = result }
        }

        if adjustments.clampedSharpen >= 0.0001, let sharpen = CIFilter(name: "CISharpenLuminance") {
            // Clamp first so the convolution does not darken the outer pixel ring.
            sharpen.setValue(output.clampedToExtent(), forKey: kCIInputImageKey)
            sharpen.setValue(adjustments.clampedSharpen, forKey: kCIInputSharpnessKey)
            if let result = sharpen.outputImage { output = result.cropped(to: extent) }
        }

        if adjustments.invert, let invert = CIFilter(name: "CIColorInvert") {
            invert.setValue(output, forKey: kCIInputImageKey)
            if let result = invert.outputImage { output = result }
        }

        let colorSpace = image.colorSpace ?? SnapshotStudioCompositor.sRGB
        return SnapshotStudioCompositor.ciContext.createCGImage(
            output.cropped(to: extent),
            from: extent,
            format: .RGBA8,
            colorSpace: colorSpace
        ) ?? image
    }
}

// MARK: - Spotlight

/// Dims the selection except for one or more rounded focus regions.
/// `focusRects` are normalized `0...1` against the selection, with the origin at the top left.
public struct SnapshotSpotlightConfig: Codable, Equatable, Sendable {
    public static let dimOpacityRange: ClosedRange<Double> = 0.15...0.88

    public var focusRects: [CGRect]
    public var dimOpacity: Double
    public var cornerRadius: CGFloat
    public var glowRim: Bool

    public init(
        focusRects: [CGRect] = [],
        dimOpacity: Double = 0.62,
        cornerRadius: CGFloat = 10,
        glowRim: Bool = true
    ) {
        self.focusRects = focusRects
        self.dimOpacity = dimOpacity
        self.cornerRadius = cornerRadius
        self.glowRim = glowRim
    }

    /// A spotlight without a focus region would only darken the capture, so it draws nothing.
    public var isActive: Bool { !normalizedFocusRects.isEmpty }

    /// Focus rects clipped to the unit square, empty ones removed.
    public var normalizedFocusRects: [CGRect] {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        return focusRects.compactMap { rect in
            let clipped = rect.standardized.intersection(unit)
            return clipped.isNull || clipped.width <= 0 || clipped.height <= 0 ? nil : clipped
        }
    }

    /// Focus rects in the same top-left logical space as `selectionRect`.
    public func focusRects(in selectionRect: CGRect) -> [CGRect] {
        let selection = selectionRect.standardized
        return normalizedFocusRects.map { rect in
            CGRect(
                x: selection.minX + rect.minX * selection.width,
                y: selection.minY + rect.minY * selection.height,
                width: rect.width * selection.width,
                height: rect.height * selection.height
            )
        }
    }

    /// Converts a top-left logical rect inside `selectionRect` into a normalized focus rect.
    public static func normalizedRect(_ rect: CGRect, in selectionRect: CGRect) -> CGRect {
        let selection = selectionRect.standardized
        guard selection.width > 0, selection.height > 0 else { return .zero }
        let std = rect.standardized
        return CGRect(
            x: (std.minX - selection.minX) / selection.width,
            y: (std.minY - selection.minY) / selection.height,
            width: std.width / selection.width,
            height: std.height / selection.height
        )
    }
}

// MARK: - Studio frame

public enum SnapshotStudioBackdrop: String, CaseIterable, Identifiable, Codable, Sendable {
    case none
    case obsidian
    case aurora
    case ocean
    case sunset
    case editorial
    case slate

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: return "Sem fundo"
        case .obsidian: return "Obsidiana"
        case .aurora: return "Aurora"
        case .ocean: return "Oceano"
        case .sunset: return "Pôr do sol"
        case .editorial: return "Editorial"
        case .slate: return "Ardósia"
        }
    }

    /// Gradient stops from the top-left corner to the bottom-right corner.
    public var gradientStops: [(color: AnnotationColor, location: CGFloat)] {
        switch self {
        case .none:
            return []
        case .obsidian:
            return [
                (Self.hex(0x07090D), 0), (Self.hex(0x10131B), 0.42),
                (Self.hex(0x181D2A), 0.78), (Self.hex(0x212838), 1)
            ]
        case .aurora:
            return [
                (Self.hex(0x0B1026), 0), (Self.hex(0x23256B), 0.34),
                (Self.hex(0x5B2BB5), 0.68), (Self.hex(0xC0337E), 1)
            ]
        case .ocean:
            return [
                (Self.hex(0x021427), 0), (Self.hex(0x083A70), 0.38),
                (Self.hex(0x1275C4), 0.74), (Self.hex(0x3FB6E8), 1)
            ]
        case .sunset:
            return [
                (Self.hex(0x2A0E4F), 0), (Self.hex(0x8C1F67), 0.34),
                (Self.hex(0xE0525A), 0.7), (Self.hex(0xF9A447), 1)
            ]
        case .editorial:
            return [
                (Self.hex(0xF7F3EA), 0), (Self.hex(0xEFE8DA), 0.5),
                (Self.hex(0xE3D9C6), 1)
            ]
        case .slate:
            return [
                (Self.hex(0x1A222C), 0), (Self.hex(0x2A3542), 0.5),
                (Self.hex(0x435162), 1)
            ]
        }
    }

    /// Soft radial glows laid over the gradient: center as a unit point (top-left origin),
    /// radius as a fraction of the canvas diagonal.
    public var ambientGlows: [(color: AnnotationColor, center: CGPoint, radius: CGFloat)] {
        switch self {
        case .none:
            return []
        case .obsidian:
            return [
                (AnnotationColor(r: 0.36, g: 0.40, b: 0.98, a: 0.30), CGPoint(x: 0.12, y: 0.08), 0.55),
                (AnnotationColor(r: 0.13, g: 0.83, b: 0.93, a: 0.14), CGPoint(x: 0.92, y: 0.96), 0.5)
            ]
        case .aurora:
            return [
                (AnnotationColor(r: 0.18, g: 0.90, b: 0.74, a: 0.42), CGPoint(x: 0.08, y: 0.12), 0.5),
                (AnnotationColor(r: 0.98, g: 0.42, b: 0.80, a: 0.32), CGPoint(x: 0.95, y: 0.88), 0.5),
                (AnnotationColor(r: 0.45, g: 0.55, b: 1.00, a: 0.26), CGPoint(x: 0.62, y: 0.18), 0.4)
            ]
        case .ocean:
            return [
                (AnnotationColor(r: 0.30, g: 0.92, b: 1.00, a: 0.32), CGPoint(x: 0.88, y: 0.14), 0.5),
                (AnnotationColor(r: 0.05, g: 0.30, b: 0.70, a: 0.40), CGPoint(x: 0.10, y: 0.92), 0.55)
            ]
        case .sunset:
            return [
                (AnnotationColor(r: 1.00, g: 0.80, b: 0.42, a: 0.38), CGPoint(x: 0.90, y: 0.90), 0.5),
                (AnnotationColor(r: 0.55, g: 0.25, b: 0.95, a: 0.34), CGPoint(x: 0.10, y: 0.10), 0.5)
            ]
        case .editorial:
            return [
                (AnnotationColor(r: 1.00, g: 0.98, b: 0.94, a: 0.85), CGPoint(x: 0.22, y: 0.14), 0.5),
                (AnnotationColor(r: 0.86, g: 0.76, b: 0.60, a: 0.28), CGPoint(x: 0.90, y: 0.94), 0.45)
            ]
        case .slate:
            return [
                (AnnotationColor(r: 0.62, g: 0.74, b: 0.88, a: 0.16), CGPoint(x: 0.18, y: 0.10), 0.5),
                (AnnotationColor(r: 0.20, g: 0.26, b: 0.34, a: 0.40), CGPoint(x: 0.86, y: 0.92), 0.5)
            ]
        }
    }

    /// Colors for a picker swatch.
    public var swatchColors: [AnnotationColor] { gradientStops.map(\.color) }

    /// Light backdrops take dark header text and a lighter drop shadow.
    public var prefersDarkText: Bool { self == .editorial }

    private static func hex(_ value: UInt32) -> AnnotationColor {
        AnnotationColor(
            r: Double((value >> 16) & 0xFF) / 255,
            g: Double((value >> 8) & 0xFF) / 255,
            b: Double(value & 0xFF) / 255
        )
    }
}

public enum SnapshotAspectRatio: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto
    case widescreen16x9
    case classic4x3
    case square1x1
    case vertical9x16

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: return "Automático"
        case .widescreen16x9: return "Widescreen 16:9"
        case .classic4x3: return "Clássico 4:3"
        case .square1x1: return "Quadrado 1:1"
        case .vertical9x16: return "Vertical 9:16"
        }
    }

    /// Width divided by height, or nil for `.auto`.
    public var ratio: CGFloat? {
        switch self {
        case .auto: return nil
        case .widescreen16x9: return 16.0 / 9.0
        case .classic4x3: return 4.0 / 3.0
        case .square1x1: return 1
        case .vertical9x16: return 9.0 / 16.0
        }
    }
}

/// Presentation frame around the capture: backdrop, padding, rounded card, optional window bar,
/// title and caption, centered on a canvas of the chosen aspect ratio. Sizes are in points.
public struct SnapshotStudioFrameConfig: Codable, Equatable, Sendable {
    public var backdrop: SnapshotStudioBackdrop
    public var padding: CGFloat
    public var cornerRadius: CGFloat
    public var showWindowChrome: Bool
    public var title: String?
    public var caption: String?
    public var aspectRatio: SnapshotAspectRatio

    public init(
        backdrop: SnapshotStudioBackdrop = .none,
        padding: CGFloat = 44,
        cornerRadius: CGFloat = 14,
        showWindowChrome: Bool = false,
        title: String? = nil,
        caption: String? = nil,
        aspectRatio: SnapshotAspectRatio = .auto
    ) {
        self.backdrop = backdrop
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.showWindowChrome = showWindowChrome
        self.title = title
        self.caption = caption
        self.aspectRatio = aspectRatio
    }

    /// Blank or whitespace-only text counts as absent.
    public var displayTitle: String? { Self.trimmed(title) }
    public var displayCaption: String? { Self.trimmed(caption) }

    public var isActive: Bool {
        backdrop != .none || displayTitle != nil || displayCaption != nil
            || aspectRatio != .auto || showWindowChrome
    }

    private static func trimmed(_ text: String?) -> String? {
        guard let text else { return nil }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

// MARK: - Studio state

public struct SnapshotStudioState: Equatable, Sendable {
    public var adjustments: SnapshotImageAdjustments
    public var spotlight: SnapshotSpotlightConfig?
    public var frame: SnapshotStudioFrameConfig
    /// A replacement image, such as an AI-edited version of the capture. Set to nil to clear it.
    public var overrideImage: CGImage?
    /// While true the render uses the original composite instead of `overrideImage`.
    public var showOriginalComparison: Bool

    public init(
        adjustments: SnapshotImageAdjustments = .init(),
        spotlight: SnapshotSpotlightConfig? = nil,
        frame: SnapshotStudioFrameConfig = .init(),
        overrideImage: CGImage? = nil,
        showOriginalComparison: Bool = false
    ) {
        self.adjustments = adjustments
        self.spotlight = spotlight
        self.frame = frame
        self.overrideImage = overrideImage
        self.showOriginalComparison = showOriginalComparison
    }

    /// True when the override image is the one being rendered.
    public var usesOverrideImage: Bool { overrideImage != nil && !showOriginalComparison }

    public var hasActiveEffects: Bool {
        !adjustments.isIdentity || spotlight?.isActive == true || frame.isActive || usesOverrideImage
    }

    public static func == (lhs: SnapshotStudioState, rhs: SnapshotStudioState) -> Bool {
        lhs.adjustments == rhs.adjustments
            && lhs.spotlight == rhs.spotlight
            && lhs.frame == rhs.frame
            && lhs.overrideImage === rhs.overrideImage
            && lhs.showOriginalComparison == rhs.showOriginalComparison
    }
}

// MARK: - Compositor

public enum SnapshotStudioCompositor {
    /// Largest canvas side the frame renderer produces, in pixels.
    public static let maxCanvasSide = 16_384

    static let sRGB: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// CIContext is thread safe and expensive to create, so one instance is shared.
    /// The sRGB working space makes invert a direct `1 - value` flip of the stored pixels.
    nonisolated(unsafe) static let ciContext = CIContext(options: [
        .workingColorSpace: sRGB,
        .cacheIntermediates: false
    ])

    private static let rimColor = CGColor(srgbRed: 0.72, green: 0.96, blue: 1.0, alpha: 0.9)
    private static let rimGlowColor = CGColor(srgbRed: 0.30, green: 0.88, blue: 1.0, alpha: 0.85)

    /// Draws the spotlight veil into a flipped (top-left origin) logical context, such as
    /// `CaptureCanvasView.draw(_:)`. `selectionRect` uses the same coordinates as the context.
    public static func drawSpotlight(_ config: SnapshotSpotlightConfig, in selectionRect: CGRect, ctx: CGContext) {
        let selection = selectionRect.standardized
        let holes = config.focusRects(in: selection)
        guard !holes.isEmpty, selection.width > 0, selection.height > 0 else { return }
        let opacity = config.dimOpacity.clamped(to: SnapshotSpotlightConfig.dimOpacityRange)

        let holePaths = holes.map { rect -> CGPath in
            let radius = max(0, min(config.cornerRadius, min(rect.width, rect.height) / 2))
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: selection)

        // Clip out each hole in turn (intersection of complements), so overlapping
        // focus rects stay lit instead of re-darkening their shared area.
        ctx.saveGState()
        for path in holePaths {
            ctx.beginPath()
            ctx.addRect(selection.insetBy(dx: -2, dy: -2))
            ctx.addPath(path)
            ctx.clip(using: .evenOdd)
        }
        ctx.setFillColor(CGColor(srgbRed: 0.01, green: 0.02, blue: 0.04, alpha: opacity))
        ctx.fill(selection)
        ctx.restoreGState()

        guard config.glowRim else { return }
        // Shadow blur is measured in device pixels, so scale it with the current transform.
        let deviceScale = max(1, hypot(ctx.ctm.a, ctx.ctm.b))
        for (index, path) in holePaths.enumerated() {
            ctx.saveGState()
            // Hide this rim inside the other focus regions, so overlaps glow as one outline.
            for (other, otherPath) in holePaths.enumerated() where other != index {
                ctx.beginPath()
                ctx.addRect(selection.insetBy(dx: -24, dy: -24))
                ctx.addPath(otherPath)
                ctx.clip(using: .evenOdd)
            }
            ctx.setShadow(offset: .zero, blur: 9 * deviceScale, color: rimGlowColor)
            ctx.setStrokeColor(rimColor)
            ctx.setLineWidth(1.5)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    /// Full studio render: crop or override, adjustments, spotlight, markup, then frame.
    /// The base keeps the Retina pixel density of `sourceImage`; frame sizes scale with it.
    public static func render(
        sourceImage: CGImage,
        logicalBounds: CGRect,
        selectionRect: CGRect,
        annotations: [Annotation],
        relocations: [VisualRelocationProposal] = [],
        state: SnapshotStudioState
    ) -> CGImage? {
        let clamped = selectionRect.standardized.intersection(logicalBounds)
        guard !clamped.isNull, clamped.width >= 2, clamped.height >= 2 else { return nil }

        let base: CGImage
        if state.usesOverrideImage, let override = state.overrideImage {
            base = override
        } else {
            guard let composite = AnnotationRenderer.renderComposite(
                sourceImage: sourceImage,
                logicalBounds: logicalBounds,
                selectionRect: selectionRect,
                annotations: []
            ) else { return nil }
            base = composite
        }

        var image = SnapshotImageAdjustments.apply(state.adjustments, to: base)
        if let spotlight = state.spotlight, spotlight.isActive,
           let lit = applySpotlight(spotlight, to: image, logicalSize: clamped.size) {
            image = lit
        }
        if !annotations.isEmpty || !relocations.isEmpty {
            guard let marked = AnnotationRenderer.renderComposite(
                sourceImage: image, logicalBounds: clamped, selectionRect: clamped,
                annotations: annotations, relocations: relocations
            ) else { return nil }
            image = marked
        }
        if state.frame.isActive {
            let pointScale = CGFloat(image.width) / clamped.width
            if let framed = applyFrame(state.frame, to: image, pointScale: pointScale) {
                image = framed
            }
        }
        return image
    }

    /// Draws the spotlight over `image`. `logicalSize` is the selection size in points, so
    /// corner radius and rim keep their point size on Retina pixels.
    public static func applySpotlight(_ config: SnapshotSpotlightConfig, to image: CGImage, logicalSize: CGSize) -> CGImage? {
        guard config.isActive, logicalSize.width > 0, logicalSize.height > 0 else { return image }
        let width = image.width
        let height = image.height
        guard let ctx = makeContext(width: width, height: height, colorSpace: image.colorSpace) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: CGFloat(width) / logicalSize.width, y: -CGFloat(height) / logicalSize.height)
        drawSpotlight(config, in: CGRect(origin: .zero, size: logicalSize), ctx: ctx)
        return ctx.makeImage()
    }

    /// Pixel layout of a framed render, with rects measured from the top left.
    public struct FrameLayout: Equatable, Sendable {
        public var canvasSize: CGSize
        /// The rounded card: window bar plus the image.
        public var cardRect: CGRect
        public var imageRect: CGRect
        public var titleRect: CGRect?
        public var captionRect: CGRect?
    }

    /// Computes the framed layout for an image of `imageSize` pixels at `pointScale` pixels per point.
    public static func frameLayout(
        _ config: SnapshotStudioFrameConfig,
        imageSize: CGSize,
        pointScale: CGFloat
    ) -> FrameLayout {
        let scale = max(0.25, pointScale.isFinite ? pointScale : 1)
        let padding = max(0, config.padding) * scale
        let chromeHeight = config.showWindowChrome ? chromeBarHeight * scale : 0
        let cardSize = CGSize(width: imageSize.width, height: imageSize.height + chromeHeight)
        let textWidth = max(cardSize.width, 220 * scale)

        let style = textStyle(for: config.backdrop, scale: scale)
        let titleHeight = config.displayTitle.map {
            textHeight($0, font: style.titleFont, width: textWidth, maxLines: 2)
        }
        let captionHeight = config.displayCaption.map {
            textHeight($0, font: style.captionFont, width: textWidth, maxLines: 3)
        }

        var headerHeight: CGFloat = 0
        if let titleHeight { headerHeight += titleHeight }
        if let captionHeight { headerHeight += (titleHeight == nil ? 0 : 6 * scale) + captionHeight }
        let headerGap: CGFloat = headerHeight > 0 ? 22 * scale : 0

        let contentWidth = max(cardSize.width, titleHeight == nil && captionHeight == nil ? 0 : textWidth)
            + padding * 2
        let contentHeight = padding + headerHeight + headerGap + cardSize.height + padding

        var canvasWidth = contentWidth
        var canvasHeight = contentHeight
        if let ratio = config.aspectRatio.ratio {
            if canvasWidth / canvasHeight < ratio {
                canvasWidth = canvasHeight * ratio
            } else {
                canvasHeight = canvasWidth / ratio
            }
        }
        canvasWidth = canvasWidth.rounded(.up)
        canvasHeight = canvasHeight.rounded(.up)

        let originY = ((canvasHeight - contentHeight) / 2).rounded()
        var cursorY = originY + padding

        var titleRect: CGRect?
        var captionRect: CGRect?
        let textX = ((canvasWidth - textWidth) / 2).rounded()
        if let titleHeight {
            titleRect = CGRect(x: textX, y: cursorY, width: textWidth, height: titleHeight)
            cursorY += titleHeight
        }
        if let captionHeight {
            if titleHeight != nil { cursorY += 6 * scale }
            captionRect = CGRect(x: textX, y: cursorY, width: textWidth, height: captionHeight)
            cursorY += captionHeight
        }
        cursorY += headerGap

        let cardRect = CGRect(
            x: ((canvasWidth - cardSize.width) / 2).rounded(),
            y: cursorY.rounded(),
            width: cardSize.width,
            height: cardSize.height
        )
        let imageRect = CGRect(
            x: cardRect.minX,
            y: cardRect.minY + chromeHeight,
            width: imageSize.width,
            height: imageSize.height
        )
        return FrameLayout(
            canvasSize: CGSize(width: canvasWidth, height: canvasHeight),
            cardRect: cardRect,
            imageRect: imageRect,
            titleRect: titleRect,
            captionRect: captionRect
        )
    }

    /// Places `image` on the studio frame. `pointScale` is pixels per point (2 on Retina).
    /// Returns nil when the canvas would exceed `maxCanvasSide`.
    public static func applyFrame(_ config: SnapshotStudioFrameConfig, to image: CGImage, pointScale: CGFloat) -> CGImage? {
        let scale = max(0.25, pointScale.isFinite ? pointScale : 1)
        let layout = frameLayout(config, imageSize: CGSize(width: image.width, height: image.height), pointScale: scale)
        let width = Int(layout.canvasSize.width)
        let height = Int(layout.canvasSize.height)
        guard width > 0, height > 0, width <= maxCanvasSide, height <= maxCanvasSide,
              let ctx = makeContext(width: width, height: height, colorSpace: image.colorSpace) else { return nil }
        ctx.interpolationQuality = .high
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)

        // Everything below draws in bottom-left pixel space; `flip` converts layout rects.
        func flip(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height)
        }

        drawBackdrop(config.backdrop, in: canvas, ctx: ctx)

        let card = flip(layout.cardRect)
        let radius = max(0, min(config.cornerRadius * scale, min(card.width, card.height) / 2))
        let cardPath = CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let lightBackdrop = config.backdrop.prefersDarkText

        // Deep ambient shadow plus a tight contact shadow.
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -22 * scale),
            blur: 56 * scale,
            color: CGColor(gray: 0, alpha: lightBackdrop ? 0.22 : 0.55)
        )
        ctx.setFillColor(CGColor(gray: 0.08, alpha: 1))
        ctx.addPath(cardPath)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -2 * scale),
            blur: 6 * scale,
            color: CGColor(gray: 0, alpha: lightBackdrop ? 0.14 : 0.32)
        )
        ctx.setFillColor(CGColor(gray: 0.08, alpha: 1))
        ctx.addPath(cardPath)
        ctx.fillPath()
        ctx.restoreGState()

        // Card content clipped to the rounded rect.
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()
        if config.showWindowChrome {
            drawWindowChrome(in: card, imageTop: flip(layout.imageRect).maxY, scale: scale, ctx: ctx)
        }
        ctx.draw(image, in: flip(layout.imageRect))
        ctx.restoreGState()

        // Glass hairline on the card edge.
        ctx.saveGState()
        let hairline = max(1, scale * 0.75)
        let inset = card.insetBy(dx: hairline / 2, dy: hairline / 2)
        let insetRadius = max(0, radius - hairline / 2)
        ctx.addPath(CGPath(roundedRect: inset, cornerWidth: insetRadius, cornerHeight: insetRadius, transform: nil))
        ctx.setStrokeColor(lightBackdrop ? CGColor(gray: 0, alpha: 0.14) : CGColor(gray: 1, alpha: 0.20))
        ctx.setLineWidth(hairline)
        ctx.strokePath()
        ctx.restoreGState()

        let style = textStyle(for: config.backdrop, scale: scale)
        if let title = config.displayTitle, let rect = layout.titleRect {
            drawText(title, font: style.titleFont, color: style.titleColor, in: flip(rect), ctx: ctx)
        }
        if let caption = config.displayCaption, let rect = layout.captionRect {
            drawText(caption, font: style.captionFont, color: style.captionColor, in: flip(rect), ctx: ctx)
        }

        return ctx.makeImage()
    }

    // MARK: Drawing helpers

    static let chromeBarHeight: CGFloat = 28

    private static func makeContext(width: Int, height: Int, colorSpace: CGColorSpace?) -> CGContext? {
        let space = colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? sRGB
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private static func drawBackdrop(_ backdrop: SnapshotStudioBackdrop, in canvas: CGRect, ctx: CGContext) {
        let stops = backdrop.gradientStops
        guard !stops.isEmpty,
              let gradient = CGGradient(
                colorsSpace: sRGB,
                colors: stops.map(\.color.cgColor) as CFArray,
                locations: stops.map(\.location)
              ) else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // Top-left to bottom-right in bottom-left pixel space.
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: canvas.minX, y: canvas.maxY),
            end: CGPoint(x: canvas.maxX, y: canvas.minY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )

        let diagonal = hypot(canvas.width, canvas.height)
        for glow in backdrop.ambientGlows {
            let clear = AnnotationColor(r: glow.color.r, g: glow.color.g, b: glow.color.b, a: 0)
            guard let radial = CGGradient(
                colorsSpace: sRGB,
                colors: [glow.color.cgColor, clear.cgColor] as CFArray,
                locations: [0, 1]
            ) else { continue }
            let center = CGPoint(
                x: canvas.minX + glow.center.x * canvas.width,
                y: canvas.maxY - glow.center.y * canvas.height
            )
            ctx.drawRadialGradient(
                radial,
                startCenter: center, startRadius: 0,
                endCenter: center, endRadius: glow.radius * diagonal,
                options: []
            )
        }
    }

    private static func drawWindowChrome(in card: CGRect, imageTop: CGFloat, scale: CGFloat, ctx: CGContext) {
        let bar = CGRect(x: card.minX, y: imageTop, width: card.width, height: card.maxY - imageTop)
        guard bar.height > 0 else { return }
        if let gradient = CGGradient(
            colorsSpace: sRGB,
            colors: [
                CGColor(srgbRed: 0.20, green: 0.21, blue: 0.24, alpha: 1),
                CGColor(srgbRed: 0.15, green: 0.16, blue: 0.18, alpha: 1)
            ] as CFArray,
            locations: [0, 1]
        ) {
            ctx.saveGState()
            ctx.clip(to: bar)
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: bar.minX, y: bar.maxY),
                end: CGPoint(x: bar.minX, y: bar.minY),
                options: []
            )
            ctx.restoreGState()
        }
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.45))
        ctx.fill(CGRect(x: bar.minX, y: bar.minY, width: bar.width, height: max(1, scale * 0.5)))

        let lights = [
            CGColor(srgbRed: 1.00, green: 0.37, blue: 0.34, alpha: 1),
            CGColor(srgbRed: 1.00, green: 0.74, blue: 0.18, alpha: 1),
            CGColor(srgbRed: 0.16, green: 0.79, blue: 0.25, alpha: 1)
        ]
        let diameter = 12 * scale
        for (index, color) in lights.enumerated() {
            let dot = CGRect(
                x: bar.minX + 14 * scale + CGFloat(index) * 20 * scale,
                y: bar.midY - diameter / 2,
                width: diameter,
                height: diameter
            )
            ctx.setFillColor(color)
            ctx.fillEllipse(in: dot)
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.22))
            ctx.setLineWidth(max(0.5, scale * 0.5))
            ctx.strokeEllipse(in: dot.insetBy(dx: scale * 0.25, dy: scale * 0.25))
        }
    }

    private struct TextStyle {
        var titleFont: CTFont
        var captionFont: CTFont
        var titleColor: CGColor
        var captionColor: CGColor
    }

    private static func textStyle(for backdrop: SnapshotStudioBackdrop, scale: CGFloat) -> TextStyle {
        let dark = backdrop.prefersDarkText
        return TextStyle(
            titleFont: NSFont.systemFont(ofSize: 24 * scale, weight: .semibold) as CTFont,
            captionFont: NSFont.systemFont(ofSize: 14 * scale, weight: .regular) as CTFont,
            titleColor: dark
                ? CGColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: 1)
                : CGColor(srgbRed: 0.98, green: 0.98, blue: 1.0, alpha: 1),
            captionColor: dark
                ? CGColor(srgbRed: 0.26, green: 0.26, blue: 0.30, alpha: 1)
                : CGColor(srgbRed: 0.86, green: 0.88, blue: 0.93, alpha: 0.92)
        )
    }

    private static func attributedText(_ text: String, font: CTFont, color: CGColor?) -> NSAttributedString {
        var alignment = CTTextAlignment.center
        let paragraph = withUnsafeBytes(of: &alignment) { bytes -> CTParagraphStyle in
            var setting = CTParagraphStyleSetting(
                spec: .alignment,
                valueSize: MemoryLayout<CTTextAlignment>.size,
                value: bytes.baseAddress!
            )
            return CTParagraphStyleCreate(&setting, 1)
        }
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph
        ]
        if let color {
            attributes[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = color
        }
        return NSAttributedString(string: text, attributes: attributes)
    }

    private static func textHeight(_ text: String, font: CTFont, width: CGFloat, maxLines: Int) -> CGFloat {
        let framesetter = CTFramesetterCreateWithAttributedString(attributedText(text, font: font, color: nil))
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: 0), nil,
            CGSize(width: width, height: .greatestFiniteMagnitude), nil
        )
        let lineHeight = (CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)).rounded(.up)
        return min(suggested.height.rounded(.up), lineHeight * CGFloat(maxLines)) + 2
    }

    private static func drawText(_ text: String, font: CTFont, color: CGColor, in rect: CGRect, ctx: CGContext) {
        let framesetter = CTFramesetterCreateWithAttributedString(attributedText(text, font: font, color: color))
        let frame = CTFramesetterCreateFrame(
            framesetter, CFRange(location: 0, length: 0), CGPath(rect: rect, transform: nil), nil
        )
        ctx.saveGState()
        ctx.textMatrix = .identity
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
