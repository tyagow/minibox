import AppKit
import CoreGraphics
import Testing
@testable import MiniBoxCore
@testable import MiniBoxSharedCore
@testable import PrismTool

/// A visual opened large on the Chat stage fills the room: a native diagram is laid out again at a larger text size
/// until it fits, and a picture grows only up to 2× its own pixels.
@Suite("Chat stage: an expanded visual fills the room")
struct ChatStageFillTests {
    static let order = """
    flowchart TD
      A[Pedido feito] --> B[Pagamento aprovado]
      B --> C[Separação]
      C --> D[Entrega]
    """

    /// Text height in a width, from its length: 8 pt per character, 18 pt per line, both times the unit.
    static func layout(_ diagram: MiniBoxDiagram, lens: MiniBoxDiagramLens = .flow, width: CGFloat, unit: CGFloat) -> MiniBoxDiagramLayout {
        MiniBoxDiagramLayout(diagram, lens: lens, width: width, unit: unit) { text, width, _ in
            (CGFloat(text.count) * 8 * unit / width).rounded(.up) * 18 * unit
        }
    }

    @Test("The content box holds every cell and is narrower than the flow's full width")
    func contentBounds() throws {
        let diagram = try #require(MiniBoxDiagram(mermaid: Self.order))
        let layout = Self.layout(diagram, width: 1200, unit: 1)
        let box = layout.contentBounds(unit: 1)
        #expect(layout.size.width == 1200)
        #expect(box.width < 400, "a 4-step chain is one column, not the whole width: \(box)")
        for frame in layout.frames.values { #expect(box.contains(frame)) }
    }

    @Test("A short flow grows until the room's height stops it, and stays inside the room",
          arguments: [CGSize(width: 1100, height: 700), CGSize(width: 960, height: 560)])
    func growsToFill(_ room: CGSize) throws {
        let diagram = try #require(MiniBoxDiagram(mermaid: Self.order))
        let factor = MiniBoxDiagramLayout.fillFactor(in: room, range: 0.8...2.2, unit: { $0 }) {
            Self.layout(diagram, width: room.width, unit: $0)
        }
        #expect(factor > 1.3, "the drawing stayed near its inline size: \(factor)")
        let box = Self.layout(diagram, width: room.width, unit: factor).contentBounds(unit: factor)
        #expect(box.width <= room.width && box.height <= room.height)
        // A little larger would no longer fit, unless the cap stopped it first.
        if factor < 2.2 {
            let bigger = Self.layout(diagram, width: room.width, unit: factor + 0.05).contentBounds(unit: factor + 0.05)
            #expect(bigger.height > room.height || bigger.width > room.width)
        }
    }

    @Test("A drawing too big even at the smallest size returns the smallest, and the room scrolls")
    func tooBig() throws {
        let diagram = try #require(MiniBoxDiagram(mermaid: Self.order))
        let factor = MiniBoxDiagramLayout.fillFactor(in: CGSize(width: 300, height: 80), range: 0.8...2.2, unit: { $0 }) {
            Self.layout(diagram, width: 300, unit: $0)
        }
        #expect(factor == 0.8)
        #expect(MiniBoxDiagramLayout.fillFactor(in: .zero, range: 0.8...2.2, unit: { $0 }) { Self.layout(diagram, width: 1, unit: $0) } == 1)
    }

    @Test("Scaled text is not clamped to the reading range, and keeps the spacing")
    func scaledText() {
        let metrics = MiniBoxScaleMetrics(text: 1.44, density: .xl)
        let big = metrics.scaledText(by: 2)
        #expect(abs(big.text - 2.88) < 0.0001 && big.density == .xl)
        #expect(big.space(10) == metrics.space(10))
        #expect(metrics.scaledText(by: 1) == metrics && metrics.scaledText(by: .nan) == metrics)
    }

    @Test("A picture in the viewer fits at most 2 points per pixel")
    @MainActor func pictureCap() {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 360, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 320, height: 180)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        #expect(MiniBoxViewerItem.pixelSize(of: image) == CGSize(width: 640, height: 360))
        // 100% is 320 × 180 pt (one pixel per Retina pixel); on a huge screen the fit stops at 4× = 2 pt per pixel.
        let zoom = MiniBoxViewerItem.image(image, id: "x", title: "x", accent: .purple).makeZoom()
        let model = zoom as? MiniBoxVisualZoomModel
        #expect(model != nil)
        model?.layout(container: CGSize(width: 5000, height: 4000), content: CGSize(width: 320, height: 180))
        #expect(model?.effectiveScale == 4)
    }
}
