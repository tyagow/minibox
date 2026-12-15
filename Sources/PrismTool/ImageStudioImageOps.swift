import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A change the Estúdio makes without an engine. Each one becomes a new version; the source stays as it was.
public enum ImageStudioLocalEdit: Equatable, Sendable {
    /// A quarter turn: clockwise when true.
    case rotate(clockwise: Bool)
    case flip(horizontal: Bool)
    /// A rectangle in 0...1 image space, top-left origin.
    case crop(CGRect)
    /// A new pixel size.
    case resize(CGSize)
    /// The same pixels as a new version.
    case duplicate
    /// Exposure, contrast, color, sharpness and vignette, baked in.
    case adjust(ImageStudioAdjustments)
    /// Only the selection, on a transparent background.
    case isolate(ImageStudioMask)

    /// The short line the version keeps as its prompt.
    public var title: String {
        switch self {
        case .rotate(let clockwise): clockwise ? "Girar 90° à direita" : "Girar 90° à esquerda"
        case .flip(let horizontal): horizontal ? "Espelhar na horizontal" : "Espelhar na vertical"
        case .crop: "Recortar"
        case .resize(let size): "Redimensionar para \(Int(size.width))×\(Int(size.height))"
        case .duplicate: "Cópia"
        case .adjust(let adjustments): adjustments.summary
        case .isolate: "Isolar a seleção"
        }
    }
}

/// The aspect presets of the crop.
public enum ImageStudioCropAspect: String, CaseIterable, Identifiable, Sendable {
    case free, square, fourThree, threeTwo, sixteenNine, nineSixteen, fourFive

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .free: "Livre"
        case .square: "1:1"
        case .fourThree: "4:3"
        case .threeTwo: "3:2"
        case .sixteenNine: "16:9"
        case .nineSixteen: "9:16"
        case .fourFive: "4:5"
        }
    }

    /// Width over height, nil for Livre.
    public var ratio: CGFloat? {
        switch self {
        case .free: nil
        case .square: 1
        case .fourThree: 4.0 / 3
        case .threeTwo: 3.0 / 2
        case .sixteenNine: 16.0 / 9
        case .nineSixteen: 9.0 / 16
        case .fourFive: 4.0 / 5
        }
    }
}

/// Pixel work for the Estúdio: decode, turn, mirror, crop, resize and encode. Pure functions, safe off the main actor.
public enum ImageStudioImageOps {
    public static func cgImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    public static func encode(_ image: CGImage, as type: UTType, quality: CGFloat = 0.92) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        let options: [CFString: Any] = type == .png ? [:] : [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Applies `edit` to a picture and returns PNG data, or nil when the picture cannot be read.
    public static func apply(_ edit: ImageStudioLocalEdit, to data: Data) -> Data? {
        if edit == .duplicate { return data }
        guard let image = cgImage(from: data) else { return nil }
        let result: CGImage?
        switch edit {
        case .rotate(let clockwise): result = rotate(image, clockwise: clockwise)
        case .flip(let horizontal): result = flip(image, horizontal: horizontal)
        case .crop(let rect): result = crop(image, normalized: rect)
        case .resize(let size): result = resize(image, to: size)
        case .duplicate: result = image
        case .adjust(let adjustments): result = adjustments.apply(to: image)
        case .isolate(let mask): result = cutout(image, mask: mask)
        }
        return result.flatMap { encode($0, as: .png) }
    }

    static func context(width: Int, height: Int, like image: CGImage) -> CGContext? {
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// A quarter turn. The width and the height swap.
    public static func rotate(_ image: CGImage, clockwise: Bool) -> CGImage? {
        let width = image.width, height = image.height
        guard let ctx = context(width: height, height: width, like: image) else { return nil }
        ctx.interpolationQuality = .none
        // CoreGraphics is y-up: a visual clockwise turn is a rotation by -90°.
        if clockwise {
            ctx.translateBy(x: 0, y: CGFloat(width))
            ctx.rotate(by: -.pi / 2)
        } else {
            ctx.translateBy(x: CGFloat(height), y: 0)
            ctx.rotate(by: .pi / 2)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    public static func flip(_ image: CGImage, horizontal: Bool) -> CGImage? {
        let width = image.width, height = image.height
        guard let ctx = context(width: width, height: height, like: image) else { return nil }
        ctx.interpolationQuality = .none
        if horizontal {
            ctx.translateBy(x: CGFloat(width), y: 0)
            ctx.scaleBy(x: -1, y: 1)
        } else {
            ctx.translateBy(x: 0, y: CGFloat(height))
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    /// Crops to a 0...1 rectangle with a top-left origin, the same space the canvas uses.
    public static func crop(_ image: CGImage, normalized rect: CGRect) -> CGImage? {
        let pixels = pixelRect(normalized: rect, width: image.width, height: image.height)
        guard pixels.width >= 1, pixels.height >= 1 else { return nil }
        // `cropping(to:)` reads rows from the top, like the canvas.
        return image.cropping(to: pixels)
    }

    static func pixelRect(normalized rect: CGRect, width: Int, height: Int) -> CGRect {
        let clamped = clampCrop(rect)
        let x = (clamped.minX * CGFloat(width)).rounded(), y = (clamped.minY * CGFloat(height)).rounded()
        let maxX = (clamped.maxX * CGFloat(width)).rounded(), maxY = (clamped.maxY * CGFloat(height)).rounded()
        return CGRect(x: x, y: y, width: max(1, maxX - x), height: max(1, maxY - y))
    }

    public static func resize(_ image: CGImage, to size: CGSize) -> CGImage? {
        let width = max(1, Int(size.width.rounded())), height = max(1, Int(size.height.rounded()))
        guard width <= 16_384, height <= 16_384, let ctx = context(width: width, height: height, like: image) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    /// Keeps a crop inside the picture and at least 2% wide and tall.
    public static func clampCrop(_ rect: CGRect) -> CGRect {
        guard rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let minimum: CGFloat = 0.02
        let width = min(1, max(minimum, rect.width)), height = min(1, max(minimum, rect.height))
        let x = min(1 - width, max(0, rect.minX)), y = min(1 - height, max(0, rect.minY))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// The largest centered crop of `ratio` (width over height, in pixels) inside a picture of `imageSize`.
    public static func centeredCrop(ratio: CGFloat?, imageSize: CGSize) -> CGRect {
        guard let ratio, ratio > 0, imageSize.width > 0, imageSize.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let imageRatio = imageSize.width / imageSize.height
        if ratio >= imageRatio {
            let height = imageRatio / ratio
            return CGRect(x: 0, y: (1 - height) / 2, width: 1, height: height)
        }
        let width = ratio / imageRatio
        return CGRect(x: (1 - width) / 2, y: 0, width: width, height: 1)
    }

    /// Moves a corner of the crop to `point` (0...1), keeping `ratio` when one is set. `corner` counts clockwise from top-left.
    public static func dragCorner(_ corner: Int, of rect: CGRect, to point: CGPoint, ratio: CGFloat?, imageSize: CGSize) -> CGRect {
        let px = min(1, max(0, point.x)), py = min(1, max(0, point.y))
        // The corner opposite the dragged one stays put.
        let fixed: CGPoint = switch corner {
        case 0: CGPoint(x: rect.maxX, y: rect.maxY)
        case 1: CGPoint(x: rect.minX, y: rect.maxY)
        case 2: CGPoint(x: rect.minX, y: rect.minY)
        default: CGPoint(x: rect.maxX, y: rect.minY)
        }
        var width = abs(px - fixed.x), height = abs(py - fixed.y)
        if let ratio, imageSize.width > 0, imageSize.height > 0 {
            // Convert the pixel ratio into 0...1 space, then follow the larger movement.
            let unitRatio = ratio * imageSize.height / imageSize.width
            if width / max(height, 0.0001) > unitRatio { height = width / unitRatio } else { width = height * unitRatio }
            let maxWidth = corner == 0 || corner == 3 ? fixed.x : 1 - fixed.x
            let maxHeight = corner == 0 || corner == 1 ? fixed.y : 1 - fixed.y
            if width > maxWidth { width = maxWidth; height = width / unitRatio }
            if height > maxHeight { height = maxHeight; width = height * unitRatio }
        }
        width = max(0.02, width)
        height = max(0.02, height)
        let x = corner == 0 || corner == 3 ? fixed.x - width : fixed.x
        let y = corner == 0 || corner == 1 ? fixed.y - height : fixed.y
        return clampCrop(CGRect(x: x, y: y, width: width, height: height))
    }
}
