import AppKit
import CoreGraphics
import Foundation

public enum AnnotationRenderer {
    /// Draws a single annotation in a flipped (top-left origin) logical coordinate space.
    public static func draw(
        _ annotation: Annotation,
        in ctx: CGContext,
        sourceImage: CGImage?,
        logicalBounds: CGRect,
        isSelected: Bool = false
    ) {
        ctx.saveGState()
        defer { ctx.restoreGState() }

        switch annotation.kind {
        case .freehand(let points, let isHighlighter):
            drawFreehand(
                points: points,
                color: annotation.color,
                strokeWidth: isHighlighter ? max(16, annotation.strokeWidth * 4.2) : annotation.strokeWidth,
                alpha: isHighlighter ? 0.36 : 1.0,
                in: ctx
            )

        case .line(let start, let end):
            ctx.setStrokeColor(annotation.color.cgColor)
            ctx.setLineWidth(annotation.strokeWidth)
            ctx.setLineCap(.round)
            ctx.beginPath()
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.strokePath()

        case .arrow(let start, let end):
            drawArrow(
                start: start,
                end: end,
                color: annotation.color,
                strokeWidth: annotation.strokeWidth,
                in: ctx
            )

        case .rectangle(let rect, let filled):
            let std = rect.standardized
            let radius = min(4, min(std.width, std.height) * 0.15)
            let path = CGPath(roundedRect: std, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(path)
            if filled {
                ctx.setFillColor(annotation.color.cgColor)
                ctx.fillPath()
            } else {
                ctx.setStrokeColor(annotation.color.cgColor)
                ctx.setLineWidth(annotation.strokeWidth)
                ctx.setLineJoin(.round)
                ctx.strokePath()
            }

        case .ellipse(let rect, let filled):
            let std = rect.standardized
            ctx.addEllipse(in: std)
            if filled {
                ctx.setFillColor(annotation.color.cgColor)
                ctx.fillPath()
            } else {
                ctx.setStrokeColor(annotation.color.cgColor)
                ctx.setLineWidth(annotation.strokeWidth)
                ctx.strokePath()
            }

        case .text(let origin, let text, let fontSize):
            drawText(
                text: text,
                origin: origin,
                fontSize: fontSize,
                color: annotation.color,
                in: ctx
            )

        case .pixelate(let rect, let blockSize):
            drawPixelate(
                rect: rect.standardized,
                blockSize: blockSize,
                sourceImage: sourceImage,
                logicalBounds: logicalBounds,
                in: ctx
            )

        case .stepBadge(let center, let number, let radius):
            drawStepBadge(
                center: center,
                number: number,
                radius: radius,
                color: annotation.color,
                in: ctx
            )
        }

        if isSelected {
            let box = annotation.boundingBox
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.systemBlue.cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.stroke(box)
            ctx.restoreGState()
        }
    }

    /// Renders the final Retina-resolution cropped CGImage with all annotations and relocation ghosts composited.
    public static func renderComposite(
        sourceImage: CGImage,
        logicalBounds: CGRect,
        selectionRect: CGRect,
        annotations: [Annotation],
        relocations: [VisualRelocationProposal] = []
    ) -> CGImage? {
        let clamped = selectionRect.standardized.intersection(logicalBounds)
        guard clamped.width >= 2, clamped.height >= 2 else { return nil }

        let scaleX = CGFloat(sourceImage.width) / logicalBounds.width
        let scaleY = CGFloat(sourceImage.height) / logicalBounds.height

        let pixelCropRect = CGRect(
            x: ((clamped.minX - logicalBounds.minX) * scaleX).rounded(.down),
            y: ((clamped.minY - logicalBounds.minY) * scaleY).rounded(.down),
            width: max(1, (clamped.width * scaleX).rounded(.up)),
            height: max(1, (clamped.height * scaleY).rounded(.up))
        )

        guard let cropped = sourceImage.cropping(to: pixelCropRect) else { return nil }

        if annotations.isEmpty && relocations.isEmpty { return cropped }
        let outW = cropped.width
        let outH = cropped.height
        let colorSpace = sourceImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        // Draw base image upright in standard CG coordinates.
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: outW, height: outH))

        // Switch to flipped (top-left origin) logical display coordinates shifted to clamped.origin.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(outH))
        ctx.scaleBy(x: scaleX, y: -scaleY)
        ctx.translateBy(x: -clamped.minX, y: -clamped.minY)

        let previousNSContext = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        defer { NSGraphicsContext.current = previousNSContext }

        for annotation in annotations {
            draw(
                annotation,
                in: ctx,
                sourceImage: sourceImage,
                logicalBounds: logicalBounds,
                isSelected: false
            )
        }
        // Relocations must sample the marked-up crop so a moved region cannot reveal hidden text.
        if !relocations.isEmpty {
            guard let marked = ctx.makeImage() else { return nil }
            for proposal in relocations {
                CaptureRelocationRenderer.draw(proposal, sourceImage: marked, logicalBounds: clamped, in: ctx)
            }
        }
        ctx.restoreGState()

        return ctx.makeImage()
    }

    public static func pngData(from image: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: - Primitives

    private static func drawFreehand(
        points: [CGPoint],
        color: AnnotationColor,
        strokeWidth: CGFloat,
        alpha: CGFloat,
        in ctx: CGContext
    ) {
        guard !points.isEmpty else { return }
        ctx.setStrokeColor(color.cgColor.copy(alpha: alpha) ?? color.cgColor)
        ctx.setFillColor(color.cgColor.copy(alpha: alpha) ?? color.cgColor)
        ctx.setLineWidth(strokeWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if points.count == 1 {
            let p = points[0]
            ctx.fillEllipse(in: CGRect(x: p.x - strokeWidth / 2, y: p.y - strokeWidth / 2, width: strokeWidth, height: strokeWidth))
            return
        }

        ctx.beginPath()
        ctx.move(to: points[0])
        if points.count == 2 {
            ctx.addLine(to: points[1])
        } else {
            for idx in 1..<(points.count - 1) {
                let mid = CGPoint(
                    x: (points[idx].x + points[idx + 1].x) / 2,
                    y: (points[idx].y + points[idx + 1].y) / 2
                )
                ctx.addQuadCurve(to: mid, control: points[idx])
            }
            if let last = points.last {
                ctx.addLine(to: last)
            }
        }
        ctx.strokePath()
    }

    private static func drawArrow(
        start: CGPoint,
        end: CGPoint,
        color: AnnotationColor,
        strokeWidth: CGFloat,
        in ctx: CGContext
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 1 else { return }

        let angle = atan2(dy, dx)
        let headLength = min(max(strokeWidth * 4.2, 16), length * 0.48)
        let headAngle: CGFloat = .pi / 6.5

        let shaftEnd = CGPoint(
            x: end.x - cos(angle) * (headLength * 0.72),
            y: end.y - sin(angle) * (headLength * 0.72)
        )

        // Subtle drop shadow for crisp visibility over light/dark backgrounds
        ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 2, color: CGColor(gray: 0, alpha: 0.35))

        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(strokeWidth)
        ctx.setLineCap(.round)
        ctx.beginPath()
        ctx.move(to: start)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()

        let p1 = CGPoint(
            x: end.x - headLength * cos(angle - headAngle),
            y: end.y - headLength * sin(angle - headAngle)
        )
        let p2 = CGPoint(
            x: end.x - headLength * cos(angle + headAngle),
            y: end.y - headLength * sin(angle + headAngle)
        )

        ctx.setFillColor(color.cgColor)
        ctx.beginPath()
        ctx.move(to: end)
        ctx.addLine(to: p1)
        ctx.addLine(to: p2)
        ctx.closePath()
        ctx.fillPath()
    }

    private static func drawText(
        text: String,
        origin: CGPoint,
        fontSize: CGFloat,
        color: AnnotationColor,
        in ctx: CGContext
    ) {
        guard !text.isEmpty else { return }
        let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.75)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color.nsColor,
            .shadow: shadow
        ]
        let attributed = NSAttributedString(string: text, attributes: attrs)
        let size = attributed.size()

        // Subtle contrasting pill backdrop when text is dark or light so it always pops cleanly
        let isDarkText = (0.299 * color.r + 0.587 * color.g + 0.114 * color.b) < 0.35
        let pillRect = CGRect(
            x: origin.x - 6,
            y: origin.y - 3,
            width: size.width + 12,
            height: size.height + 6
        )
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.setFillColor(isDarkText ? CGColor(gray: 1, alpha: 0.78) : CGColor(gray: 0, alpha: 0.42))
        ctx.fillPath()
        ctx.restoreGState()

        attributed.draw(at: origin)
    }

    private static func drawPixelate(
        rect: CGRect,
        blockSize: CGFloat,
        sourceImage: CGImage?,
        logicalBounds: CGRect,
        in ctx: CGContext
    ) {
        let clipped = rect.intersection(logicalBounds)
        guard clipped.width >= 2, clipped.height >= 2 else { return }

        func obscure() {
            ctx.setFillColor(CGColor(gray: 0.2, alpha: 1))
            ctx.fill(clipped)
        }
        guard let sourceImage else { return obscure() }

        let scaleX = CGFloat(sourceImage.width) / logicalBounds.width
        let scaleY = CGFloat(sourceImage.height) / logicalBounds.height
        let cropPixels = CGRect(
            x: ((clipped.minX - logicalBounds.minX) * scaleX).rounded(.down),
            y: ((clipped.minY - logicalBounds.minY) * scaleY).rounded(.down),
            width: max(1, (clipped.width * scaleX).rounded(.up)),
            height: max(1, (clipped.height * scaleY).rounded(.up))
        )

        guard let subImage = sourceImage.cropping(to: cropPixels) else { return obscure() }

        // Fast, deterministic nearest-neighbor mosaic redaction
        let effectiveBlock = max(6, blockSize)
        let smallW = max(1, Int((clipped.width / effectiveBlock).rounded()))
        let smallH = max(1, Int((clipped.height / effectiveBlock).rounded()))

        let colorSpace = sourceImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let smallCtx = CGContext(
            data: nil,
            width: smallW,
            height: smallH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return obscure() }

        smallCtx.interpolationQuality = .low
        smallCtx.draw(subImage, in: CGRect(x: 0, y: 0, width: smallW, height: smallH))
        guard let tiny = smallCtx.makeImage() else { return obscure() }

        // Draw nearest-neighbor upscaled back into flipped context
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.translateBy(x: clipped.minX, y: clipped.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(tiny, in: CGRect(x: 0, y: 0, width: clipped.width, height: clipped.height))
        ctx.restoreGState()
    }

    private static func drawStepBadge(
        center: CGPoint,
        number: Int,
        radius: CGFloat,
        color: AnnotationColor,
        in ctx: CGContext
    ) {
        let circleRect = CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        )

        ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3, color: CGColor(gray: 0, alpha: 0.4))
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: circleRect)

        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.92))
        ctx.setLineWidth(2)
        ctx.strokeEllipse(in: circleRect)

        let label = "\(number)"
        let luminance = 0.299 * color.r + 0.587 * color.g + 0.114 * color.b
        let textColor: NSColor = luminance > 0.65 ? .black : .white
        let font = NSFont.systemFont(ofSize: radius * 1.1, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor
        ]
        let attributed = NSAttributedString(string: label, attributes: attrs)
        let textSize = attributed.size()
        let textOrigin = CGPoint(
            x: center.x - textSize.width / 2,
            y: center.y - textSize.height / 2
        )
        attributed.draw(at: textOrigin)
    }
}
