import CoreGraphics
import CoreImage
import Foundation

/// The pro adjustments, all on the Mac with Core Image. Zero is "as it was" for every one.
public struct ImageStudioAdjustments: Equatable, Sendable {
    /// Stops of light, -2...2.
    public var exposure: Double = 0
    /// -1...1.
    public var contrast: Double = 0
    /// -1 (gray) ... 1.
    public var saturation: Double = 0
    /// -1 (cool) ... 1 (warm).
    public var temperature: Double = 0
    /// 0...1.
    public var sharpen: Double = 0
    /// 0...1.
    public var vignette: Double = 0

    public init(exposure: Double = 0, contrast: Double = 0, saturation: Double = 0, temperature: Double = 0,
                sharpen: Double = 0, vignette: Double = 0) {
        self.exposure = exposure
        self.contrast = contrast
        self.saturation = saturation
        self.temperature = temperature
        self.sharpen = sharpen
        self.vignette = vignette
    }

    public static let identity = ImageStudioAdjustments()
    public var isIdentity: Bool { self == .identity }

    /// One slider of the panel: its name, its range and where it sits.
    public enum Control: String, CaseIterable, Identifiable, Sendable {
        case exposure, contrast, saturation, temperature, sharpen, vignette

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .exposure: "Exposição"
            case .contrast: "Contraste"
            case .saturation: "Saturação"
            case .temperature: "Temperatura"
            case .sharpen: "Nitidez"
            case .vignette: "Vinheta"
            }
        }

        public var range: ClosedRange<Double> {
            switch self {
            case .exposure: -2...2
            case .contrast, .saturation, .temperature: -1...1
            case .sharpen, .vignette: 0...1
            }
        }

        public var keyPath: WritableKeyPath<ImageStudioAdjustments, Double> {
            switch self {
            case .exposure: \.exposure
            case .contrast: \.contrast
            case .saturation: \.saturation
            case .temperature: \.temperature
            case .sharpen: \.sharpen
            case .vignette: \.vignette
            }
        }

        /// The value as the panel says it: "+0,5 EV", "-20", "6500 K".
        public func label(_ value: Double) -> String {
            switch self {
            case .exposure: String(format: "%+.1f EV", value).replacingOccurrences(of: ".", with: ",")
            case .temperature: "\(Int(ImageStudioAdjustments.kelvin(value))) K"
            default: value == 0 ? "0" : String(format: "%+d", Int((value * 100).rounded()))
            }
        }
    }

    /// The white point the temperature slider moves to: 3500 K (cool) to 9500 K (warm) around daylight.
    static func kelvin(_ value: Double) -> Double { 6500 + value * 3000 }

    /// One line for the version this makes: "Ajustes: exposição +0,5 EV, vinheta +40".
    public var summary: String {
        let parts = Control.allCases.compactMap { control -> String? in
            let value = self[keyPath: control.keyPath]
            return value == 0 ? nil : "\(control.title.lowercased()) \(control.label(value))"
        }
        return parts.isEmpty ? "Ajustes" : "Ajustes: " + parts.joined(separator: ", ")
    }

    /// The picture with every adjustment applied, the same size. Nil when Core Image cannot draw it.
    public func apply(to image: CGImage) -> CGImage? {
        guard !isIdentity else { return image }
        let extent = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var output = CIImage(cgImage: image)
        if exposure != 0 {
            output = output.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: exposure])
        }
        if contrast != 0 || saturation != 0 {
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1 + contrast * 0.5,
                kCIInputSaturationKey: 1 + saturation,
                kCIInputBrightnessKey: 0
            ])
        }
        if temperature != 0 {
            // The neutral is the light the picture was "shot" in; asking for a warmer neutral cools it, so swap the sign.
            output = output.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: CGFloat(Self.kelvin(-temperature)), y: 0),
                "inputTargetNeutral": CIVector(x: 6500, y: 0)
            ])
        }
        if sharpen > 0 {
            output = output.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: sharpen * 1.6,
                                                                              kCIInputRadiusKey: 1.6])
        }
        if vignette > 0 {
            output = output.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: vignette * 1.6,
                                                                      kCIInputRadiusKey: max(extent.width, extent.height) / 220])
        }
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        return ImageStudioMask.ciContext.createCGImage(output.cropped(to: extent), from: extent, format: .RGBA8, colorSpace: space)
    }
}

extension ImageStudioImageOps {
    /// The picture where the mask is white, transparent where it is black; soft edges stay soft.
    public static func cutout(_ image: CGImage, mask: ImageStudioMask) -> CGImage? {
        let full = mask.scaled(width: image.width, height: image.height)
        guard let alpha = full.grayImage, let context = context(width: image.width, height: image.height, like: image) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.clear(rect)
        context.clip(to: rect, mask: alpha)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// Layers drawn in order, bottom first, each at its opacity. The first fixes the size.
    public static func composite(_ layers: [(data: Data, opacity: Double)]) -> Data? {
        let images = layers.compactMap { layer in cgImage(from: layer.data).map { ($0, layer.opacity) } }
        guard let base = images.first?.0, let context = context(width: base.width, height: base.height, like: base) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        context.interpolationQuality = .high
        for (image, opacity) in images where opacity > 0 {
            context.setAlpha(CGFloat(min(1, opacity)))
            context.draw(image, in: rect)
        }
        return context.makeImage().flatMap { encode($0, as: .png) }
    }

    /// Whether any pixel is not fully opaque, so the canvas shows a checkerboard and export keeps PNG.
    public static func hasTransparency(_ data: Data) -> Bool {
        guard let image = cgImage(from: data) else { return false }
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        let size = 64
        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        let drew: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        guard drew else { return false }
        return stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] < 250 }
    }

    /// The picture on a larger canvas of `ratio` (width over height), centered, and the mask of the new border:
    /// what an engine fills to "Expandir". The border is a blurred stretch of the edge, so engines without a mask
    /// still see colors that continue the picture.
    public static func outpaintCanvas(_ image: CGImage, ratio: CGFloat, maxSide: Int = 4096) -> (source: Data, mask: Data, size: CGSize)? {
        guard ratio > 0 else { return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        var newW = w, newH = h
        if ratio > w / h { newW = (h * ratio).rounded() } else { newH = (w / ratio).rounded() }
        // Grow by at least 12% on one side, so "Expandir" never returns the same frame.
        if newW == w && newH == h {
            newW = (w * 1.25).rounded()
            newH = (h * 1.25).rounded()
        }
        let scale = min(1, CGFloat(maxSide) / max(newW, newH))
        let canvasW = Int((newW * scale).rounded()), canvasH = Int((newH * scale).rounded())
        let picW = w * scale, picH = h * scale
        let picture = CGRect(x: (CGFloat(canvasW) - picW) / 2, y: (CGFloat(canvasH) - picH) / 2, width: picW, height: picH).integral
        guard let ctx = context(width: canvasW, height: canvasH, like: image) else { return nil }
        let full = CGRect(x: 0, y: 0, width: canvasW, height: canvasH)
        ctx.interpolationQuality = .high
        // A soft stretched copy behind, then the sharp picture on top.
        if let blurred = CIImage(cgImage: image).clampedToExtent().applyingGaussianBlur(sigma: 24)
            .cropped(to: CGRect(x: 0, y: 0, width: image.width, height: image.height)) as CIImage?,
           let back = ImageStudioMask.ciContext.createCGImage(blurred, from: blurred.extent) {
            ctx.draw(back, in: full)
        }
        ctx.draw(image, in: picture)
        let mask = ImageStudioMask.draw(width: canvasW, height: canvasH) { context in
            context.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
            context.setFillColor(gray: 0, alpha: 1)
            // Keep a 2-pixel overlap so the seam blends.
            context.fill(picture.insetBy(dx: 2, dy: 2))
        }
        guard let canvas = ctx.makeImage(), let source = encode(canvas, as: .png), let maskPNG = mask.grayImage.flatMap({ encode($0, as: .png) })
        else { return nil }
        return (source, maskPNG, CGSize(width: canvasW, height: canvasH))
    }
}
