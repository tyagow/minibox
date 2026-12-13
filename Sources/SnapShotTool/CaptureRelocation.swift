import CoreGraphics
import Foundation

/// Positions are logical points from the top left, with positive y pointing down.
public struct VisualRelocationProposal: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sourceRect: CGRect
    public let targetRect: CGRect
    public let elementLabel: String?
    public let alignmentHint: String?

    public init(
        id: UUID = UUID(), sourceRect: CGRect, targetRect: CGRect,
        elementLabel: String? = nil, alignmentHint: String? = nil
    ) {
        self.id = id
        self.sourceRect = sourceRect.standardized
        self.targetRect = targetRect.standardized
        self.elementLabel = elementLabel
        self.alignmentHint = alignmentHint
    }

    public var deltaX: CGFloat { ((targetRect.minX - sourceRect.minX) * 2).rounded() / 2 }
    public var deltaY: CGFloat { ((targetRect.minY - sourceRect.minY) * 2).rounded() / 2 }

    private func number(_ value: CGFloat) -> String {
        Double(value == 0 ? 0 : value).formatted(
            .number.locale(Locale(identifier: "pt_BR")).grouping(.never).precision(.fractionLength(0...2))
        )
    }

    private func signed(_ value: CGFloat) -> String {
        (value > 0 ? "+" : "") + number(value)
    }

    fileprivate var badge: String { "Δx \(signed(deltaX)) / Δy \(signed(deltaY)) pt" }

    public var instructionPTBR: String {
        let element = elementLabel.map { "\"\($0)\"" } ?? "elemento"
        let from = "\(number(sourceRect.minX))×\(number(sourceRect.minY))"
        let to = "\(number(targetRect.minX))×\(number(targetRect.minY))"
        let size = "\(number(sourceRect.width))×\(number(sourceRect.height))"
        let hint = alignmentHint.map { " · \($0)" } ?? ""
        return "Mover \(element): Δx \(signed(deltaX)) pt, Δy \(signed(deltaY)) pt "
            + "(origem \(from) → destino \(to) · \(size) pt)\(hint)"
    }
}

public enum CaptureRelocationRenderer {
    /// Like AnnotationRenderer.draw, the caller supplies a flipped logical context.
    public static func draw(
        _ proposal: VisualRelocationProposal, sourceImage: CGImage,
        logicalBounds: CGRect, in ctx: CGContext
    ) {
        let source = proposal.sourceRect
        let target = proposal.targetRect
        let visible = source.intersection(logicalBounds)
        guard !visible.isEmpty, !target.isEmpty else { return }
        let sx = CGFloat(sourceImage.width) / logicalBounds.width
        let sy = CGFloat(sourceImage.height) / logicalBounds.height
        let pixels = visible.offsetBy(dx: -logicalBounds.minX, dy: -logicalBounds.minY)
            .applying(CGAffineTransform(scaleX: sx, y: sy)).integral
        guard let crop = sourceImage.cropping(to: pixels) else { return }

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: logicalBounds)
        ctx.saveGState()
        ctx.clip(to: target)
        ctx.setAlpha(0.82)
        ctx.interpolationQuality = .none
        // Preserve the offset of a partially clipped source and align its native pixels.
        ctx.translateBy(x: target.minX, y: target.minY)
        ctx.scaleBy(x: target.width / source.width, y: target.height / source.height)
        ctx.translateBy(x: logicalBounds.minX + pixels.minX / sx - source.minX,
                        y: logicalBounds.minY + pixels.maxY / sy - source.minY)
        ctx.scaleBy(x: 1 / sx, y: -1 / sy)
        ctx.draw(crop, in: CGRect(origin: .zero, size: pixels.size))
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        ctx.setStrokeColor(red: 0.60, green: 0.66, blue: 0.74, alpha: 0.95)
        ctx.stroke(source, width: 1.5)
        ctx.restoreGState()

        let accent = AnnotationColor(r: 0.20, g: 0.91, b: 0.82)
        ctx.setStrokeColor(accent.cgColor)
        ctx.stroke(target, width: 2)
        let arrow = Annotation(id: proposal.id, kind: .arrow(
            start: CGPoint(x: source.midX, y: source.midY),
            end: CGPoint(x: target.midX, y: target.midY)
        ), color: accent, strokeWidth: 2)
        AnnotationRenderer.draw(arrow, in: ctx, sourceImage: nil, logicalBounds: logicalBounds)

        let above = target.minY - CaptureBadge.height - 6
        let y = above >= logicalBounds.minY ? above : target.maxY + 6
        CaptureBadge.draw(proposal.badge, at: CGPoint(x: target.minX, y: y), within: logicalBounds, in: ctx)
    }

    public static func buildAgentMarkdown(for proposals: [VisualRelocationProposal]) -> String {
        guard !proposals.isEmpty else { return "" }
        let instructions = proposals.enumerated().map { index, proposal in
            let line = proposal.instructionPTBR.split(whereSeparator: \.isNewline).joined(separator: " ")
            return "\(index + 1). \(line)"
        }
        return "### Ajustes de posição (pt, origem no canto superior esquerdo)\n\n"
            + instructions.joined(separator: "\n")
    }
}
