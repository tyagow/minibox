import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import Vision

/// On-device subject finding with Apple Vision: the object under a click, every object at once, or a person.
/// Nothing leaves the Mac. Every call is synchronous and safe off the main actor; the state runs them detached.
public enum ImageStudioVision {
    /// Where a selection came from, said in words on the canvas.
    public enum Source: String, Equatable, Sendable {
        case object, allObjects, person, saliency, color

        public var title: String {
            switch self {
            case .object: "Objeto (Vision)"
            case .allObjects: "Objetos principais (Vision)"
            case .person: "Pessoa (Vision)"
            case .saliency: "Área de destaque (Vision)"
            case .color: "Cor parecida"
            }
        }
    }

    public struct Found: Equatable, Sendable {
        public let mask: ImageStudioMask
        public let source: Source
    }

    /// The magic select: the object Vision finds under `point`, else the region of similar color around it.
    public static func magicSelect(_ image: CGImage, at point: CGPoint, tolerance: CGFloat) -> Found {
        let size = ImageStudioMask.workingSize(for: CGSize(width: image.width, height: image.height))
        if let object = objectMask(image, at: point, width: size.width, height: size.height), !object.isEmpty {
            return Found(mask: object, source: .object)
        }
        let flood = ImageStudioMask.floodFill(image, seed: point, tolerance: tolerance, width: size.width, height: size.height)
        return Found(mask: flood, source: .color)
    }

    /// Every object in the foreground, then a person, then the most salient area. Nil when none is found.
    public static func subject(_ image: CGImage) -> Found? {
        let size = ImageStudioMask.workingSize(for: CGSize(width: image.width, height: image.height))
        if let all = objectMask(image, at: nil, width: size.width, height: size.height), !all.isEmpty {
            return Found(mask: all, source: .allObjects)
        }
        if let person = personMask(image, width: size.width, height: size.height), person.coverage > 0.01 {
            return Found(mask: person, source: .person)
        }
        if let salient = saliencyMask(image, width: size.width, height: size.height), salient.coverage > 0.01 {
            return Found(mask: salient, source: .saliency)
        }
        return nil
    }

    /// The picture with only its subject, the rest transparent, at full size. Nil when Vision finds no subject.
    public static func removeBackground(_ data: Data) -> (png: Data, source: Source)? {
        guard let image = ImageStudioImageOps.cgImage(from: data), let found = subject(image),
              let cut = ImageStudioImageOps.cutout(image, mask: found.mask.refined(1).feathered(0.8)),
              let png = ImageStudioImageOps.encode(cut, as: .png) else { return nil }
        return (png, found.source)
    }

    // MARK: Requests

    /// The instance under `point` (or all instances when `point` is nil), scaled to the working size.
    static func objectMask(_ image: CGImage, at point: CGPoint?, width: Int, height: Int) -> ImageStudioMask? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        guard let observation = request.results?.first else { return nil }
        var instances = observation.allInstances
        if let point {
            let labels = observation.instanceMask
            guard let label = label(in: labels, at: point), label != 0 else { return nil }
            instances = IndexSet(integer: label)
        }
        guard !instances.isEmpty,
              let buffer = try? observation.generateScaledMaskForImage(forInstances: instances, from: handler) else { return nil }
        return mask(from: buffer, width: width, height: height)
    }

    static func personMask(_ image: CGImage, width: Int, height: Int) -> ImageStudioMask? {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        guard let buffer = request.results?.first?.pixelBuffer else { return nil }
        return mask(from: buffer, width: width, height: height)
    }

    static func saliencyMask(_ image: CGImage, width: Int, height: Int) -> ImageStudioMask? {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        guard let observation = request.results?.first else { return nil }
        // The heat map is coarse: keep its warm half, then smooth it to an object-like shape.
        return mask(from: observation.pixelBuffer, width: width, height: height)?.feathered(6).hardened
    }

    /// The label of the instance map under a point in 0...1 space, top-left origin.
    static func label(in buffer: CVPixelBuffer, at point: CGPoint) -> Int? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        let x = min(w - 1, max(0, Int(point.x * CGFloat(w)))), y = min(h - 1, max(0, Int(point.y * CGFloat(h))))
        return Int(base.load(fromByteOffset: y * row + x, as: UInt8.self))
    }

    /// A one-channel buffer (8-bit or 32-bit float, 0...1) as a mask at the working size.
    static func mask(from buffer: CVPixelBuffer, width: Int, height: Int) -> ImageStudioMask? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        var bytes = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let value: Float
                switch format {
                case kCVPixelFormatType_OneComponent32Float:
                    value = base.load(fromByteOffset: y * row + x * 4, as: Float.self)
                default:
                    value = Float(base.load(fromByteOffset: y * row + x, as: UInt8.self)) / 255
                }
                bytes[y * w + x] = UInt8(max(0, min(255, (value * 255).rounded())))
            }
        }
        return ImageStudioMask(width: w, height: h, pixels: bytes).scaled(width: width, height: height)
    }
}
