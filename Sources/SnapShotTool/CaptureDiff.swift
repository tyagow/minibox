import CoreGraphics
import Foundation

public struct CaptureDiffRegion: Equatable, Sendable {
    /// Both frames use the top-left origin of the source image.
    public let rect: CGRect
    public let normalizedRect: CGRect
    public let changedPixels: Int

    public init(rect: CGRect, imageSize: CGSize, changedPixels: Int) {
        self.rect = rect
        self.normalizedRect = CGRect(
            x: rect.minX / imageSize.width, y: rect.minY / imageSize.height,
            width: rect.width / imageSize.width, height: rect.height / imageSize.height
        )
        self.changedPixels = changedPixels
    }
}

public struct CaptureDiffReport: Equatable, Sendable {
    public let referenceSize: CGSize
    public let currentSize: CGSize
    public var compatibleGeometry: Bool { referenceSize == currentSize }
    public let changedPixelRatio: Double?
    public let regions: [CaptureDiffRegion]
    /// Pass these pixel rectangles directly to renderSplitCurtain.
    public var changedRegions: [CGRect] { regions.map(\.rect) }

    public var summaryPTBR: String {
        guard compatibleGeometry else {
            return "As capturas têm dimensões diferentes. Não foi possível comparar os pixels."
        }
        guard let ratio = changedPixelRatio else { return "Não foi possível ler os pixels das capturas." }
        guard ratio > 0 else { return "Nenhum pixel alterado (0,0%)." }
        let percentage = ratio < 0.0005 ? "Menos de 0,1%" :
            String(format: "%.1f%%", locale: Locale(identifier: "pt_BR"), ratio * 100)
        let count = regions.count == 1 ? "1 região" : "\(regions.count) regiões"
        return "\(percentage) dos pixels alterados em \(count)."
    }
}

public enum CaptureDiffEngine {
    private static func bitmap(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    public static func analyze(
        reference: CGImage, current: CGImage, channelTolerance: UInt8 = 12, gridCellSize: Int = 24
    ) -> CaptureDiffReport {
        let width = reference.width
        let height = reference.height
        let size = CGSize(width: width, height: height)
        let currentSize = CGSize(width: current.width, height: current.height)
        guard size == currentSize,
              let before = bitmap(width: width, height: height),
              let after = bitmap(width: width, height: height) else {
            return CaptureDiffReport(referenceSize: size, currentSize: currentSize,
                                     changedPixelRatio: nil, regions: [])
        }
        // Normalize color space, stride and channel order. Bitmap memory starts at the top row.
        let bounds = CGRect(origin: .zero, size: size)
        before.draw(reference, in: bounds)
        after.draw(current, in: bounds)
        defer { withExtendedLifetime((before, after)) {} }
        let a = before.data!.assumingMemoryBound(to: SIMD4<UInt8>.self)
        let b = after.data!.assumingMemoryBound(to: SIMD4<UInt8>.self)
        let side = min(max(1, gridCellSize), max(width, height))
        let columns = (width + side - 1) / side
        let rows = (height + side - 1) / side
        var cells = Array(repeating: Cell(), count: columns * rows)

        for y in 0..<height {
            let row = y * width
            let cellRow = y / side * columns
            for column in 0..<columns {
                let start = column * side
                let end = min(start + side, width)
                var first = end
                var last = start
                var count = 0
                for x in start..<end {
                    let lhs = a[row + x], rhs = b[row + x]
                    if lhs == rhs { continue }
                    let difference = pointwiseMax(lhs, rhs) &- pointwiseMin(lhs, rhs)
                    if difference.max() > channelTolerance {
                        first = min(first, x)
                        last = x
                        count += 1
                    }
                }
                if count > 0 {
                    let run = CGRect(x: first, y: y, width: last - first + 1, height: 1)
                    let index = cellRow + column
                    cells[index].rect = cells[index].rect.union(run)
                    cells[index].count += count
                }
            }
        }

        let regions = cluster(&cells, columns: columns, size: size)
        let changed = regions.reduce(0) { $0 + $1.changedPixels }
        return CaptureDiffReport(referenceSize: size, currentSize: currentSize,
                                 changedPixelRatio: Double(changed) / Double(width * height), regions: regions)
    }

    private struct Cell {
        var rect = CGRect.null
        var count = 0
    }

    /// Join edge-connected cells, preserving the tight bounds of actual changes.
    private static func cluster(_ cells: inout [Cell], columns: Int, size: CGSize) -> [CaptureDiffRegion] {
        var regions: [CaptureDiffRegion] = []
        for seed in cells.indices where cells[seed].count > 0 {
            var pending = [seed]
            var rect = CGRect.null
            var count = 0
            while let index = pending.popLast() {
                guard cells[index].count > 0 else { continue }
                rect = rect.union(cells[index].rect)
                count += cells[index].count
                cells[index].count = 0
                if index >= columns { pending.append(index - columns) }
                if index + columns < cells.count { pending.append(index + columns) }
                if index % columns > 0 { pending.append(index - 1) }
                if index % columns < columns - 1 { pending.append(index + 1) }
            }
            regions.append(CaptureDiffRegion(rect: rect, imageSize: size, changedPixels: count))
        }
        return regions
    }

    public static func renderSplitCurtain(
        reference: CGImage, current: CGImage, splitFraction: CGFloat, highlightRegions: [CGRect] = []
    ) -> CGImage? {
        guard reference.width == current.width, reference.height == current.height,
              let ctx = bitmap(width: current.width, height: current.height) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: current.width, height: current.height)
        let split = (min(1, max(0, splitFraction)) * bounds.width).rounded()
        ctx.interpolationQuality = .none
        let halves = bounds.divided(atDistance: split, from: .minXEdge)
        for (image, clip) in [(reference, halves.slice), (current, halves.remainder)] where !clip.isEmpty {
            ctx.saveGState()
            ctx.clip(to: clip)
            ctx.draw(image, in: bounds)
            ctx.restoreGState()
        }
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.setShouldAntialias(false)
        let amber = CGColor(red: 1, green: 0.75, blue: 0.28, alpha: 1)
        ctx.setStrokeColor(amber)
        ctx.setFillColor(amber)
        for rect in highlightRegions {
            let box = bounds.intersection(rect.integral)
            guard !box.isEmpty else { continue }
            if min(box.width, box.height) <= 1 {
                ctx.fill(box)
            } else {
                ctx.stroke(box.insetBy(dx: 0.5, dy: 0.5), width: 1)
            }
        }
        if split > 0 && split < bounds.width {
            ctx.setFillColor(red: 0.28, green: 0.88, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: split - 1, y: 0, width: 1, height: bounds.height))
            ctx.setFillColor(amber)
            ctx.fill(CGRect(x: split, y: 0, width: 1, height: bounds.height))
        }
        return ctx.makeImage()
    }
}

@MainActor
public final class SnapshotReferenceStore {
    public struct Reference: Sendable {
        public let image: CGImage
        public let sourceRect: CGRect
        public let displayID: CGDirectDisplayID
    }

    public static let shared = SnapshotReferenceStore()
    public private(set) var latest: Reference?
    public private(set) var previous: Reference?

    public init() {}

    public func record(image: CGImage, sourceRect: CGRect, displayID: CGDirectDisplayID) {
        previous = latest
        latest = Reference(image: image, sourceRect: sourceRect, displayID: displayID)
    }

    public func clear() {
        previous = nil
        latest = nil
    }
}
