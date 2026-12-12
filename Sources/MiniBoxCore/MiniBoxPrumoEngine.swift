import CoreGraphics
import Foundation
import Observation
import Vision

public enum PrumoMetric: Sendable, Equatable {
    case minContrast(targetRatio: Double = 4.5)
    case maxHeightPt(Double)
    case minWidthPt(Double)
    case maxWidthPt(Double)

    public var target: Double {
        switch self {
        case let .minContrast(n), let .maxHeightPt(n), let .minWidthPt(n), let .maxWidthPt(n): n
        }
    }

    public var label: String {
        switch self {
        case .minContrast: "Contraste ≥"
        case .maxHeightPt: "Altura ≤"
        case .minWidthPt: "Largura ≥"
        case .maxWidthPt: "Largura ≤"
        }
    }

    public func formatted(_ value: Double) -> String {
        let number = value.formatted(.number.locale(Locale(identifier: "pt_BR")).precision(.fractionLength(2)))
        if case .minContrast = self { return number + ":1" }
        return number + " pt"
    }

    public func compare(_ value: Double?) -> PrumoEvaluationResult {
        guard let value, value.isFinite, target.isFinite, target > 0 else {
            return .unmeasured(reason: "Sem pixels suficientes ou meta inválida.")
        }
        let passes: Bool
        switch self {
        case .minContrast, .minWidthPt: passes = value >= target
        case .maxHeightPt, .maxWidthPt: passes = value <= target
        }
        return passes ? .passed(measured: value, target: target) : .failed(measured: value, target: target)
    }
}

public enum PrumoEvaluationResult: Sendable, Equatable {
    case passed(measured: Double, target: Double)
    case failed(measured: Double, target: Double)
    case unmeasured(reason: String)
}

public struct PrumoWindow: Sendable, Codable, Equatable {
    public let windowID: CGWindowID
    public let bundleID: String
    public let title: String

    public init(windowID: CGWindowID, bundleID: String, title: String) {
        self.windowID = windowID
        self.bundleID = bundleID
        self.title = title
    }

    public func matches(_ other: Self) -> Bool {
        bundleID == other.bundleID && (windowID == other.windowID || (!title.isEmpty && title == other.title))
    }
}

public struct PrumoRule: Sendable, Identifiable {
    public let id = UUID()
    public let window: PrumoWindow
    public let metric: PrumoMetric
    public let measured: Double
    public let createdAt: Date
    public var expiresAt: Date { createdAt.addingTimeInterval(24 * 3600) }

    public func handoff(crop: CGImage, png: Data, url: URL, note: String) throws -> ImageHandoffPayload {
        struct Proof: Encodable {
            let window: PrumoWindow
            let metric: String
            let measured, target: Double
            let screenshot, note: String
        }
        let key: String
        switch metric {
        case .minContrast: key = "minContrast"
        case .maxHeightPt: key = "maxHeightPt"
        case .minWidthPt: key = "minWidthPt"
        case .maxWidthPt: key = "maxWidthPt"
        }
        let proof = Proof(window: window, metric: key, measured: measured, target: metric.target,
                          screenshot: url.path, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = String(decoding: try encoder.encode(proof), as: UTF8.self)
        let brief = """
        **Prumo · Reprovado** — \(window.bundleID) · \(window.title) (#\(window.windowID))
        Corrija \(metric.label) \(metric.formatted(metric.target)). Medido agora: \(metric.formatted(measured)).
        Recorte: \(url.path)\(proof.note.isEmpty ? "" : "\nNota: " + proof.note)

        ```json
        \(json)
        ```
        """
        return ImageHandoffPayload(pngData: png, pixelWidth: crop.width, pixelHeight: crop.height,
                                   sourceName: "Prumo", initialInstruction: brief)
    }
}

public enum PrumoSealResult: Sendable {
    case sealed(PrumoRule)
    case rejectedAlreadyPassing(measured: Double)
    case unmeasured(reason: String)
}

@MainActor @Observable
public final class PrumoRuleStore {
    private var rules: [PrumoRule] = []

    public init() {}

    public func activeRules(at now: Date = .now) -> [PrumoRule] {
        rules.removeAll { $0.expiresAt <= now }
        return rules
    }

    public func replace(with rule: PrumoRule) {
        rules.removeAll { $0.window.matches(rule.window) || $0.expiresAt <= rule.createdAt }
        rules.append(rule)
    }

    public func remove(_ id: UUID) { rules.removeAll { $0.id == id } }
}

public enum MiniBoxPrumoEngine {
    public struct TextBox: Sendable {
        public let text: String
        /// Pixel coordinates, origin at the top left, like CGImage.cropping(to:).
        public let pixels: CGRect
    }

    private static let warmup: Void = {
        DispatchQueue.global(qos: .utility).async {
            guard let context = CGContext(data: nil, width: 192, height: 64, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
                  let image = context.makeImage() else { return }
            _ = textBoxes(in: image)
        }
    }()

    public static func prewarmVision() { _ = warmup }

    public static func textBoxes(in image: CGImage) -> [TextBox] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        do { try VNImageRequestHandler(cgImage: image).perform([request]) }
        catch { return [] }
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let box = VNImageRectForNormalizedRect(observation.boundingBox, image.width, image.height)
            return TextBox(text: text, pixels: CGRect(x: box.minX, y: CGFloat(image.height) - box.maxY,
                                                     width: box.width, height: box.height))
        }
    }

    public static func measureContrast(in image: CGImage, region: CGRect) -> Double? {
        guard let pixels = Pixels(image, region) else { return nil }
        // Count actual sRGB samples, preserving solid strokes even on antialiased text.
        var border = [UInt32: Int]()
        var interior = [UInt32: Int]()
        let inset = max(1, min(pixels.width, pixels.height) / 12)
        let step = max(1, Int(sqrt(Double(pixels.width * pixels.height) / 60_000)))
        for y in stride(from: 0, to: pixels.height, by: step) {
            for x in stride(from: 0, to: pixels.width, by: step) {
                guard let rgb = pixels[x, y] else { continue }
                if x < inset || y < inset || x >= pixels.width - inset || y >= pixels.height - inset {
                    border[rgb, default: 0] += 1
                } else {
                    interior[rgb, default: 0] += 1
                }
            }
        }
        guard let background = border.max(by: { ($0.value, $0.key) < ($1.value, $1.key) })?.key else { return nil }
        let base = color(background)
        // Ignore isolated noise and the antialiasing ramp. The outer luminance quantile
        // of the ink cluster represents the solid glyph strokes (light or dark).
        let ink = interior.compactMap { rgb, count -> (Double, Int)? in
            guard rgb != background else { return nil }
            let ratio = MiniBoxTheme.wcagContrastRatio(base, color(rgb))
            return ratio > 1.02 ? (ratio, count) : nil
        }.sorted { $0.0 > $1.0 }
        let count = ink.reduce(0) { $0 + $1.1 }
        guard count >= 3 else { return nil }
        var rank = max(3, count / 10)
        for (ratio, frequency) in ink {
            rank -= frequency
            if rank <= 0 { return ratio }
        }
        return nil
    }

    public static func measureSize(in image: CGImage, region: CGRect, scaleFactor: CGFloat)
        -> (widthPt: Double, heightPt: Double)? {
        guard scaleFactor.isFinite, scaleFactor > 0, let pixels = Pixels(image, region),
              pixels.hasContent else { return nil }
        return (region.width / scaleFactor, region.height / scaleFactor)
    }

    /// The input is the actual element crop, which may change size between captures.
    public static func evaluate(rule: PrumoRule, against image: CGImage?, scaleFactor: CGFloat) -> PrumoEvaluationResult {
        guard let image else { return .unmeasured(reason: "Alvo não encontrado.") }
        return measure(rule.metric, in: image, scaleFactor: scaleFactor)
    }

    public static func sealRule(window: PrumoWindow, metric: PrumoMetric, in image: CGImage,
                                scaleFactor: CGFloat, now: Date = .now) -> PrumoSealResult {
        switch measure(metric, in: image, scaleFactor: scaleFactor) {
        case let .failed(value, _):
            return .sealed(PrumoRule(window: window, metric: metric, measured: value, createdAt: now))
        case let .passed(value, _): return .rejectedAlreadyPassing(measured: value)
        case let .unmeasured(reason): return .unmeasured(reason: reason)
        }
    }

    public static func measure(_ metric: PrumoMetric, in image: CGImage, scaleFactor: CGFloat) -> PrumoEvaluationResult {
        let region = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        if case .minContrast = metric { return metric.compare(measureContrast(in: image, region: region)) }
        let size = measureSize(in: image, region: region, scaleFactor: scaleFactor)
        if case .maxHeightPt = metric { return metric.compare(size?.heightPt) }
        return metric.compare(size?.widthPt)
    }

    /// For a partial-window size rule, follow the trailing edge of the sealed fill.
    /// Multiple scan lines must agree, so a glyph alone cannot shorten the element.
    public struct Edge: Sendable {
        let vertical: Bool
        let fill: UInt32

        public init?(crop: CGImage, vertical: Bool) {
            guard let pixels = Pixels(crop, CGRect(x: 0, y: 0, width: crop.width, height: crop.height)) else { return nil }
            self.vertical = vertical
            let samples = pixels.scan(vertical: vertical, offset: min(2, (vertical ? crop.height : crop.width) - 1))
            guard let fill = samples.first(where: { color in samples.filter { $0 == color }.count >= 6 }) else { return nil }
            self.fill = fill
        }

        public func extent(in image: CGImage, search: CGRect) -> Int? {
            guard let pixels = Pixels(image, search) else { return nil }
            let length = vertical ? pixels.height : pixels.width
            var lastSolid = -1
            var foundFill = false
            for offset in 0..<length {
                let samples = pixels.scan(vertical: vertical, offset: offset)
                guard samples.count >= 7 else { return nil }
                let matching = samples.filter { value in
                    [0, 8, 16].allSatisfy { shift in
                        abs(Int((value >> shift) & 255) - Int((fill >> shift) & 255)) <= 6
                    }
                }.count
                if offset <= 2 && matching >= 5 { foundFill = true }
                // Interior text can obscure most of a row. Require the entire
                // row to leave the original fill for three consecutive pixels.
                if matching > 0 { lastSolid = offset }
                if offset - lastSolid >= 3 { return foundFill && lastSolid >= 2 ? lastSolid + 1 : nil }
            }
            return nil
        }
    }

    private static func color(_ value: UInt32) -> MiniBoxTheme.SRGB {
        .init(r: Double(value >> 16) / 255, g: Double(value >> 8 & 255) / 255, b: Double(value & 255) / 255)
    }

    private struct Pixels {
        let width, height: Int
        let context: CGContext
        let data: UnsafePointer<UInt8>

        init?(_ image: CGImage, _ region: CGRect) {
            let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            guard !region.isEmpty, bounds.contains(region), let crop = image.cropping(to: region.integral),
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8,
                                          bytesPerRow: crop.width * 4, space: space,
                                          bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                              CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = context.data else { return nil }
            width = crop.width
            height = crop.height
            self.context = context
            self.data = UnsafeRawPointer(data).assumingMemoryBound(to: UInt8.self)
            context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        subscript(x: Int, y: Int) -> UInt32? {
            let p = data + 4 * (y * width + x)
            guard p[3] == 255 else { return nil }
            return UInt32(p[0]) << 16 | UInt32(p[1]) << 8 | UInt32(p[2])
        }

        func scan(vertical: Bool, offset: Int) -> [UInt32] {
            (1...9).compactMap { n in
                vertical ? self[width * n / 10, offset] : self[offset, height * n / 10]
            }
        }

        var hasContent: Bool {
            var first: UInt32?
            for y in 0..<height {
                for x in 0..<width {
                    guard let pixel = self[x, y] else { continue }
                    if let first, pixel != first { return true }
                    first = pixel
                }
            }
            return false
        }
    }
}
