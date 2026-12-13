import AppKit
import CoreGraphics
import Foundation

public struct CaptureStripSegment: Identifiable, Sendable {
    public let id: UUID
    public let image: CGImage
    public let sourceAppName: String?
    public let displayName: String?
    public let capturedSizePt: CGSize

    public init(
        id: UUID = UUID(), image: CGImage, sourceAppName: String? = nil,
        displayName: String? = nil, capturedSizePt: CGSize
    ) {
        self.id = id
        self.image = image
        self.sourceAppName = sourceAppName
        self.displayName = displayName
        self.capturedSizePt = capturedSizePt
    }
}

public enum CaptureStripLayout: String, CaseIterable, Sendable {
    case auto, vertical, horizontal
}

public struct CaptureStripResult: Sendable {
    public let image: CGImage
    public let layoutUsed: CaptureStripLayout
    /// Native pixel frames, measured from the top left of the composed image.
    public let segmentFrames: [CGRect]
    public var segmentCount: Int { segmentFrames.count }
}

public enum CaptureStripCompositor {
    public static func chooseLayout(
        for sizes: [CGSize], preference: CaptureStripLayout = .auto
    ) -> CaptureStripLayout {
        guard preference == .auto else { return preference }
        let width = sizes.map(\.width).max() ?? 0
        let height = sizes.map(\.height).max() ?? 0
        // Occupied area is constant, so the smaller enclosing canvas wastes less.
        let vertical = width * sizes.reduce(0) { $0 + $1.height }
        let horizontal = height * sizes.reduce(0) { $0 + $1.width }
        if vertical == horizontal { return width >= height ? .vertical : .horizontal }
        return vertical < horizontal ? .vertical : .horizontal
    }

    public static func compose(
        _ segments: [CaptureStripSegment], layout: CaptureStripLayout = .auto,
        spacing: CGFloat = 12, padding: CGFloat = 12, showSourceBadges: Bool = true
    ) -> CaptureStripResult? {
        let items = segments.prefix(4)
        guard let first = items.first else { return nil }
        let sizes = items.map { CGSize(width: $0.image.width, height: $0.image.height) }
        let used = chooseLayout(for: sizes, preference: layout)
        if items.count == 1 {
            return CaptureStripResult(image: first.image, layoutUsed: used,
                                      segmentFrames: [CGRect(origin: .zero, size: sizes[0])])
        }

        let vertical = used == .vertical
        let gap = max(0, spacing.rounded())
        let inset = max(0, padding.rounded())
        var cursor = inset
        var frames: [CGRect] = []
        for size in sizes {
            let origin = CGPoint(x: vertical ? inset : cursor, y: vertical ? cursor : inset)
            frames.append(CGRect(origin: origin, size: size))
            cursor += (vertical ? size.height : size.width) + gap
        }
        let width = (frames.map(\.maxX).max() ?? 0) + inset
        let height = (frames.map(\.maxY).max() ?? 0) + inset
        guard let w = Int(exactly: width), let h = Int(exactly: height),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.setFillColor(red: 15 / 255, green: 17 / 255, blue: 21 / 255, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.translateBy(x: 0, y: height)
        ctx.scaleBy(x: 1, y: -1)
        for (index, item) in items.enumerated() {
            let frame = frames[index]
            ctx.saveGState()
            ctx.translateBy(x: frame.minX, y: frame.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(item.image, in: CGRect(origin: .zero, size: frame.size))
            ctx.restoreGState()

            if index > 0 && gap > 0 {
                let offset = ceil(gap / 2)
                let divider = vertical
                    ? CGRect(x: inset, y: frame.minY - offset, width: width - 2 * inset, height: 1)
                    : CGRect(x: frame.minX - offset, y: inset, width: 1, height: height - 2 * inset)
                ctx.setFillColor(gray: 1, alpha: 0.14)
                ctx.fill(divider)
            }
            if showSourceBadges {
                let name = item.sourceAppName ?? item.displayName
                let label = "\(index + 1)" + (name.map { " · \($0)" } ?? "")
                let area = frame.insetBy(dx: 6, dy: 6)
                CaptureBadge.draw(label, at: area.origin, within: area, in: ctx)
            }
        }
        guard let image = ctx.makeImage() else { return nil }
        return CaptureStripResult(image: image, layoutUsed: used, segmentFrames: frames)
    }
}

/// Draw directly into a flipped capture context without changing the current AppKit context.
enum CaptureBadge {
    static let height: CGFloat = 22

    static func draw(_ label: String, at point: CGPoint, within bounds: CGRect, in ctx: CGContext) {
        guard bounds.height >= height, bounds.width >= 28 else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: attributes))
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        guard let fit = CTLineCreateTruncatedLine(line, bounds.width - 16, .end, token) else { return }
        let width = ceil(CTLineGetTypographicBounds(fit, nil, nil, nil)) + 16
        let x = max(bounds.minX, min(point.x, bounds.maxX - width))
        let y = max(bounds.minY, min(point.y, bounds.maxY - height))
        let pill = CGRect(x: x, y: y, width: width, height: height)
        ctx.saveGState()
        let matrix = ctx.textMatrix
        let position = ctx.textPosition
        ctx.setFillColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 0.92)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 11, cornerHeight: 11, transform: nil))
        ctx.fillPath()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x + 8, y: y + 15)
        CTLineDraw(fit, ctx)
        ctx.textMatrix = matrix
        ctx.textPosition = position
        ctx.restoreGState()
    }
}
