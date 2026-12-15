import CoreGraphics
import CoreImage
import Foundation

/// A selection: one byte per pixel, 0 = outside, 255 = inside, rows from the top. Soft edges (a feather) sit between.
/// It lives at a working size (the long side at most `ImageStudioMask.workingSide`) so a click answers at once,
/// and it is scaled to the picture's own size only when it goes to an engine or cuts a picture.
public struct ImageStudioMask: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public private(set) var pixels: [UInt8]

    /// The long side of the working mask.
    public static let workingSide = 1024
    /// A pixel counts as selected from this value up.
    static let threshold: UInt8 = 128

    public init(width: Int, height: Int, pixels: [UInt8]? = nil) {
        self.width = max(1, width)
        self.height = max(1, height)
        let count = self.width * self.height
        if let pixels, pixels.count == count { self.pixels = pixels } else { self.pixels = [UInt8](repeating: 0, count: count) }
    }

    /// The working size for a picture of `size` pixels: the same aspect, the long side at most `workingSide`.
    public static func workingSize(for size: CGSize) -> (width: Int, height: Int) {
        let w = max(1, size.width), h = max(1, size.height)
        let scale = min(1, CGFloat(workingSide) / max(w, h))
        return (max(1, Int((w * scale).rounded())), max(1, Int((h * scale).rounded())))
    }

    public var isEmpty: Bool { !pixels.contains { $0 >= Self.threshold } }

    /// The share of the picture inside the selection, 0...1.
    public var coverage: Double {
        Double(pixels.lazy.filter { $0 >= Self.threshold }.count) / Double(max(1, pixels.count))
    }

    public subscript(x: Int, y: Int) -> UInt8 {
        guard x >= 0, y >= 0, x < width, y < height else { return 0 }
        return pixels[y * width + x]
    }

    /// The value under a point in 0...1 space, top-left origin.
    public func value(at point: CGPoint) -> UInt8 {
        self[min(width - 1, max(0, Int(point.x * CGFloat(width)))), min(height - 1, max(0, Int(point.y * CGFloat(height))))]
    }

    /// The smallest rectangle holding the selection, in 0...1 space. Nil when nothing is selected.
    public var bounds: CGRect? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            let row = y * width
            for x in 0..<width where pixels[row + x] >= Self.threshold {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: CGFloat(minX) / CGFloat(width), y: CGFloat(minY) / CGFloat(height),
                      width: CGFloat(maxX - minX + 1) / CGFloat(width), height: CGFloat(maxY - minY + 1) / CGFloat(height))
    }

    // MARK: Combine

    /// How a new selection meets the one there is: Shift adds, Option takes away, a plain click replaces.
    public enum Combine: String, Equatable, Sendable {
        case replace, add, subtract

        public init(shift: Bool, option: Bool) {
            self = option ? .subtract : shift ? .add : .replace
        }
    }

    /// `other` combined into this selection. Both must share a size; a different size is scaled first.
    public func combined(with other: ImageStudioMask, _ mode: Combine) -> ImageStudioMask {
        let other = other.width == width && other.height == height ? other : other.scaled(width: width, height: height)
        switch mode {
        case .replace: return other
        case .add: return ImageStudioMask(width: width, height: height, pixels: zip(pixels, other.pixels).map { max($0, $1) })
        case .subtract: return ImageStudioMask(width: width, height: height, pixels: zip(pixels, other.pixels).map { $0 > $1 ? $0 - $1 : 0 })
        }
    }

    public var inverted: ImageStudioMask {
        ImageStudioMask(width: width, height: height, pixels: pixels.map { 255 - $0 })
    }

    /// Hard edges: every soft pixel becomes in or out.
    public var hardened: ImageStudioMask {
        ImageStudioMask(width: width, height: height, pixels: pixels.map { $0 >= Self.threshold ? 255 : 0 })
    }

    // MARK: Edges (Core Image)

    /// A soft edge `radius` working pixels wide.
    public func feathered(_ radius: CGFloat) -> ImageStudioMask {
        guard radius > 0.1 else { return self }
        return filtered { $0.clampedToExtent().applyingGaussianBlur(sigma: Double(radius) / 2) }
    }

    /// Grows the selection by `amount` working pixels; a negative amount shrinks it.
    public func expanded(by amount: CGFloat) -> ImageStudioMask {
        let radius = abs(amount)
        guard radius >= 0.5 else { return self }
        let name = amount > 0 ? "CIMorphologyMaximum" : "CIMorphologyMinimum"
        return filtered { $0.clampedToExtent().applyingFilter(name, parameters: [kCIInputRadiusKey: radius]) }
    }

    /// Smooths a jagged edge: a short blur, then hard again at the middle, so stairs and specks go away.
    public func refined(_ strength: CGFloat = 2) -> ImageStudioMask {
        feathered(max(1, strength * 2)).hardened.removingSpecks()
    }

    /// Drops loose pixels: an inside pixel with fewer than two inside neighbours, and the same for holes.
    func removingSpecks() -> ImageStudioMask {
        var out = pixels
        for y in 0..<height {
            for x in 0..<width {
                let inside = self[x, y] >= Self.threshold
                var same = 0
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, ny >= 0, nx < width, ny < height else { same += 1; continue }
                    if (self[nx, ny] >= Self.threshold) == inside { same += 1 }
                }
                if same < 2 { out[y * width + x] = inside ? 0 : 255 }
            }
        }
        return ImageStudioMask(width: width, height: height, pixels: out)
    }

    private func filtered(_ apply: (CIImage) -> CIImage) -> ImageStudioMask {
        guard let gray = grayImage else { return self }
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        let output = apply(CIImage(cgImage: gray)).cropped(to: extent)
        var bytes = [UInt8](repeating: 0, count: width * height)
        bytes.withUnsafeMutableBytes { raw in
            ImageStudioMask.ciContext.render(output, toBitmap: raw.baseAddress!, rowBytes: width, bounds: extent, format: .L8,
                                             colorSpace: CGColorSpaceCreateDeviceGray())
        }
        return ImageStudioMask(width: width, height: height, pixels: bytes)
    }

    nonisolated(unsafe) static let ciContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    // MARK: Size

    /// The mask at another size, smooth (a scaled feather stays soft).
    public func scaled(width newWidth: Int, height newHeight: Int) -> ImageStudioMask {
        guard newWidth != width || newHeight != height else { return self }
        guard let gray = grayImage,
              let context = CGContext(data: nil, width: max(1, newWidth), height: max(1, newHeight), bitsPerComponent: 8,
                                      bytesPerRow: max(1, newWidth), space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return self }
        context.interpolationQuality = .high
        context.draw(gray, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        guard let data = context.data else { return self }
        let bytes = [UInt8](UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: newWidth * newHeight))
        return ImageStudioMask(width: newWidth, height: newHeight, pixels: bytes)
    }

    // MARK: Images

    /// The mask as a gray picture: white inside, black outside. What the engines read.
    public var grayImage: CGImage? {
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// White with the mask as its alpha, for a tint or a cut. SwiftUI masks read alpha, not brightness.
    public var alphaImage: CGImage? { Self.alphaImage(width: width, height: height, alpha: pixels) }

    /// The line around the selection, 2 working pixels wide, as an alpha picture: the marching ants run inside it.
    public var outlineImage: CGImage? {
        var edge = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let inside = self[x, y] >= Self.threshold
                let border = (x > 0 && (self[x - 1, y] >= Self.threshold) != inside)
                    || (x < width - 1 && (self[x + 1, y] >= Self.threshold) != inside)
                    || (y > 0 && (self[x, y - 1] >= Self.threshold) != inside)
                    || (y < height - 1 && (self[x, y + 1] >= Self.threshold) != inside)
                    // The edge of the picture closes a selection that touches it.
                    || (inside && (x == 0 || y == 0 || x == width - 1 || y == height - 1))
                if border { edge[y * width + x] = 255 }
            }
        }
        return Self.alphaImage(width: width, height: height, alpha: edge)
    }

    static func alphaImage(width: Int, height: Int, alpha: [UInt8]) -> CGImage? {
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for index in 0..<(width * height) {
            let a = alpha[index]
            // Premultiplied white.
            rgba[index * 4] = a
            rgba[index * 4 + 1] = a
            rgba[index * 4 + 2] = a
            rgba[index * 4 + 3] = a
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// A black and white PNG at `size` pixels (white = change, black = keep), the form the engines expect.
    public func pngData(size: CGSize) -> Data? {
        let target = scaled(width: Int(size.width.rounded()), height: Int(size.height.rounded()))
        return target.grayImage.flatMap(ChatImageStudioState.pngData(from:))
    }

    // MARK: Make

    /// Reads a gray (or any) picture as a mask: its brightness is the selection.
    public init?(image: CGImage, width: Int? = nil, height: Int? = nil) {
        let w = width ?? image.width, h = height ?? image.height
        guard w > 0, h > 0,
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = context.data else { return nil }
        self.init(width: w, height: h, pixels: [UInt8](UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h)))
    }

    /// A closed lasso: the points in 0...1 space, top-left origin.
    public static func polygon(_ points: [CGPoint], width: Int, height: Int) -> ImageStudioMask {
        draw(width: width, height: height) { context in
            guard points.count >= 3 else { return }
            context.addLines(between: points.map { CGPoint(x: $0.x * CGFloat(width), y: $0.y * CGFloat(height)) })
            context.closePath()
            context.fillPath()
        }
    }

    /// One brush stroke: points in 0...1 space, the radius as a share of the width, a hardness from 0 (soft) to 1 (hard).
    public static func stroke(_ points: [CGPoint], radius: CGFloat, hardness: CGFloat, width: Int, height: Int) -> ImageStudioMask {
        let pixelRadius = max(1, radius * CGFloat(width))
        let hard = min(1, max(0, hardness))
        // The soft part of the brush is outside the hard core, so the size the user set is where the edge is half on.
        let core = draw(width: width, height: height) { context in
            let mapped = points.map { CGPoint(x: $0.x * CGFloat(width), y: $0.y * CGFloat(height)) }
            guard let first = mapped.first else { return }
            if mapped.count == 1 {
                context.fillEllipse(in: CGRect(x: first.x - pixelRadius, y: first.y - pixelRadius, width: pixelRadius * 2, height: pixelRadius * 2))
            } else {
                context.setLineWidth(pixelRadius * 2)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.addLines(between: mapped)
                context.strokePath()
            }
        }
        return hard >= 0.99 ? core : core.feathered(pixelRadius * (1 - hard))
    }

    /// Draws white on black in a top-left space and reads the result as a mask.
    static func draw(width: Int, height: Int, _ body: (CGContext) -> Void) -> ImageStudioMask {
        let w = max(1, width), h = max(1, height)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return ImageStudioMask(width: w, height: h) }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // The bitmap's first row is the top: flip so y grows down like the canvas.
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(gray: 1, alpha: 1)
        context.setStrokeColor(gray: 1, alpha: 1)
        body(context)
        guard let data = context.data else { return ImageStudioMask(width: w, height: h) }
        return ImageStudioMask(width: w, height: h, pixels: [UInt8](UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h)))
    }

    /// The classic magic wand: every pixel joined to the seed whose color is within `tolerance` (0...255) of it.
    /// The fallback when Vision finds no object under the click, and exact on flat shapes and skies.
    public static func floodFill(_ image: CGImage, seed: CGPoint, tolerance: CGFloat, width: Int, height: Int) -> ImageStudioMask {
        let w = max(1, width), h = max(1, height)
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = rgba.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return ImageStudioMask(width: w, height: h) }
        let sx = min(w - 1, max(0, Int(seed.x * CGFloat(w)))), sy = min(h - 1, max(0, Int(seed.y * CGFloat(h))))
        let start = (sy * w + sx) * 4
        let r0 = Int(rgba[start]), g0 = Int(rgba[start + 1]), b0 = Int(rgba[start + 2])
        let limit = Int((tolerance * tolerance * 3).rounded())
        var out = [UInt8](repeating: 0, count: w * h)
        var stack = [sy * w + sx]
        out[sy * w + sx] = 255
        while let index = stack.popLast() {
            let x = index % w, y = index / w
            for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                let nx = x + dx, ny = y + dy
                guard nx >= 0, ny >= 0, nx < w, ny < h else { continue }
                let next = ny * w + nx
                guard out[next] == 0 else { continue }
                let p = next * 4
                let dr = Int(rgba[p]) - r0, dg = Int(rgba[p + 1]) - g0, db = Int(rgba[p + 2]) - b0
                if dr * dr + dg * dg + db * db <= limit {
                    out[next] = 255
                    stack.append(next)
                }
            }
        }
        return ImageStudioMask(width: w, height: h, pixels: out)
    }
}
