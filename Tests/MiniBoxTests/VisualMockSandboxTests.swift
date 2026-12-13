import Foundation
import MiniBoxCore
import Testing

@Suite("VisualMockSandbox")
struct VisualMockSandboxTests {
    @Test("A scaled click keeps the same viewport coordinates across JSON formats")
    func review() throws {
        let payload = """
        {"reviewID":"r","viewport_width":800,"viewportHeight":540,"allow_pins":true,
         "variants":[{"id":"A","kind":"html","content":"<b>Olá</b>"},
                     {"id":"B","kind":"image_file","filePath":"/tmp/mock.png"}]}
        """
        let decoder = JSONDecoder()
        let mock = try decoder.decode(MiniBoxVisualMock.self, from: Data(payload.utf8))
        #expect(mock.reviewID == "r" && mock.variants.last?.filePath == "/tmp/mock.png")
        let bounded = MiniBoxVisualMock(viewportWidth: 0, viewportHeight: 2000, variants: mock.variants)
        #expect(bounded.viewportWidth == 240 && bounded.viewportHeight == 1400)
        let encoded = try JSONEncoder().encode(mock)
        #expect(try decoder.decode(MiniBoxVisualMock.self, from: encoded) == mock)

        let rect = CGRect(x: 10, y: 20, width: 400, height: 270)
        let viewport = CGSize(width: mock.viewportWidth, height: mock.viewportHeight)
        let pin = try #require(MiniBoxVisualPinGeometry.makePin(
            id: "p", number: 1, variantID: "A", location: CGPoint(x: 143, y: 155),
            renderedRect: rect, viewport: viewport, note: "Aumentar"
        ))
        let camel = """
        {"id":"p","number":1,"variantID":"A","xPct":33.3,"yPct":50,"viewportX":266,"viewportY":270,"note":"Aumentar"}
        """
        #expect(try decoder.decode(MiniBoxVisualPin.self, from: Data(camel.utf8)) == pin)
        let result = try JSONEncoder().encode(pin)
        #expect(String(decoding: result, as: UTF8.self).contains("\"variant_id\""))
        #expect(try decoder.decode(MiniBoxVisualPin.self, from: result) == pin)
        #expect(MiniBoxVisualPinGeometry.makePin(number: 2, variantID: "A", location: .zero,
                                               renderedRect: rect, viewport: viewport) == nil)
    }

    @Test("Offline documents strip active content and reject invalid inputs")
    func offline() {
        let html = MiniBoxVisualMockHTMLSanitizer.wrapOfflineDocument("""
        <svg><ScRiPt type="text/javascript">
        unwanted()
        </ScRiPt><rect/></svg>
        """, kind: .svg)
        #expect(html.contains("default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src 'none'; script-src 'none'; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none';"))
        #expect(html.contains("--mb-bg") && html.contains("-apple-system") && html.contains("<rect/>"))
        #expect(!html.lowercased().contains("<script") && !html.contains("unwanted"))
        let invalid = #"{"variants":[{"id":"A","kind":"image_file","file_path":"/tmp/../other.png"}]}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(MiniBoxVisualMock.self, from: Data(invalid.utf8)) }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(MiniBoxVisualMock.self, from: Data(#"{"variants":[]}"#.utf8))
        }
        let oversized = String(repeating: "á", count: 131_073)
        #expect(MiniBoxVisualMockVariant(id: "A", label: "A", kind: .html, content: oversized).content == nil)
    }
}
