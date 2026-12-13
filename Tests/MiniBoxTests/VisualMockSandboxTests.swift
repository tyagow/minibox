import Foundation
import SwiftUI
@testable import MiniBoxCore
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

    @Test("Only recognized bracketed prefixes are review categories")
    func categories() {
        for category in ["Layout", "Texto", "Fluxo", "Visual"] {
            let note = "[\(category)] Ajustar [A] e [B]"
            let parsed = MiniBoxVisualMockReviewView.parseCategoryTag(from: note)
            #expect(parsed.category == category)
            #expect(parsed.body == "Ajustar [A] e [B]")
            #expect("[\(parsed.category ?? "")] \(parsed.body)" == note)
        }
        for note in ["Sem categoria", "[Outro] manter", "[Layout]sem espaço"] {
            let parsed = MiniBoxVisualMockReviewView.parseCategoryTag(from: note)
            #expect(parsed.category == nil && parsed.body == note)
        }
    }

    @MainActor @Test("Stage comparison requires two variants and preserves distinct corner targets")
    func stage() throws {
        let a = MiniBoxVisualMockVariant(id: "one", label: "A", kind: .html, content: "A")
        let b = MiniBoxVisualMockVariant(id: "two", label: "B", kind: .html, content: "B")
        let single = MiniBoxVisualMockReviewView(mock: .init(variants: [a]), selectedVariantID: .constant(a.id), pins: .constant([]))
        #expect(!single.isStageMode && !single.canCompare)
        let studio = MiniBoxVisualMockReviewView(mock: .init(variants: [a, b]), selectedVariantID: .constant(a.id),
                                               pins: .constant([]), isStageMode: true)
        #expect(studio.isStageMode && studio.canCompare)
        let pins = (1...3).map {
            MiniBoxVisualPin(number: $0, variantID: b.id, xPct: 100, yPct: 100, viewportX: 800, viewportY: 540, note: "Canto")
        }
        let centers = MiniBoxVisualMockReviewView.resolvedPinCenters(pins, in: CGSize(width: 320, height: 216))
        let points = try pins.map { pin in try #require(centers[pin.id]) }
        for (i, point) in points.enumerated() {
            for other in points.dropFirst(i + 1) {
                #expect(hypot(point.x - other.x, point.y - other.y) >= 28)
            }
        }
    }

    @MainActor @Test("Review studio PNGs", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] != nil))
    func previews() async throws {
        _ = NSApplication.shared
        let a = try prototype(false), b = try prototype(true)
        let mock = MiniBoxVisualMock(viewportWidth: 640, viewportHeight: 440, variants: [a, b])
        let pins = [
            MiniBoxVisualPin(number: 1, variantID: a.id, xPct: 49, yPct: 24, viewportX: 314, viewportY: 106,
                             note: "[Texto] Usar o nome completo da trilha."),
            MiniBoxVisualPin(number: 2, variantID: a.id, xPct: 68, yPct: 52, viewportX: 435, viewportY: 229,
                             note: "[Visual] Marcar o pico da subida."),
            MiniBoxVisualPin(number: 3, variantID: a.id, xPct: 93, yPct: 83, viewportX: 595, viewportY: 365,
                             note: "[Fluxo] Abrir o mapa antes de iniciar."),
            MiniBoxVisualPin(number: 4, variantID: b.id, xPct: 47, yPct: 84, viewportX: 301, viewportY: 370,
                             note: "[Layout] Alinhar os dados da rota.")
        ]
        let stage = MiniBoxVisualMockReviewView(mock: mock, selectedVariantID: .constant(a.id), pins: .constant(pins),
                                              isStageMode: true, onToggleTheater: {})
        let compare = MiniBoxVisualMockReviewView(mock: mock, selectedVariantID: .constant(a.id), pins: .constant(pins),
                                                isStageMode: true, comparingWith: b.id)
        let compact = MiniBoxVisualMockReviewView(mock: mock, selectedVariantID: .constant(a.id), pins: .constant(pins))
        try await SurfacePreviewTests.write(stage, CGSize(width: 1100, height: 660), "q03d-review-studio-stage-100")
        try await SurfacePreviewTests.write(compare.environment(\.miniboxScale, .init(text: 1.25)),
                                            CGSize(width: 1400, height: 590), "q03d-review-studio-compare-125")
        try await SurfacePreviewTests.write(compact.environment(\.miniboxScale, .init(text: 1.44, density: .xl)),
                                            CGSize(width: 640, height: 640), "q03d-review-studio-compact-144xl")
    }

    // Raster fixtures exercise the real offline image path without depending on WebKit snapshot timing.
    @MainActor private func prototype(_ alternate: Bool) throws -> MiniBoxVisualMockVariant {
        let accent = alternate ? Color(red: 0.76, green: 0.68, blue: 1) : Color(red: 0.58, green: 0.85, blue: 1)
        let art = VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label("Trilhas", systemImage: "mountain.2.fill").bold()
                Spacer()
                Text("GAROPABA  /  SC").font(.system(size: 13, weight: .medium, design: .monospaced))
            }.foregroundStyle(accent)
            Text("Morro da Silveira").font(.system(size: 31, weight: .bold))
            Text("Percurso circular   ·   Intermediário").foregroundStyle(accent)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<60, id: \.self) { i in
                    let x = Double(i)
                    let height = 28 + 100 * exp(-pow((x - 38) / 10, 2)) + 38 * exp(-pow((x - 15) / 6, 2))
                    Capsule().fill(accent.gradient).frame(height: height + 9 * sin(x * 0.8))
                }
            }.frame(height: 150)
            HStack(spacing: 22) {
                Text("18,2 km").bold()
                Text("↗ 640 m").bold()
                Spacer()
                Text(alternate ? "Ver mapa" : "Iniciar rota").bold().padding().padding(.horizontal, 12)
                    .foregroundStyle(Color.black).background(accent, in: Capsule())
            }
        }
        .font(.system(size: 18)).foregroundStyle(Color.white)
        .padding(38).frame(width: 640, height: 440)
        .background(alternate ? Color(red: 0.15, green: 0.12, blue: 0.22) : Color(red: 0.09, green: 0.16, blue: 0.21))
        let renderer = ImageRenderer(content: art)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        return .init(id: alternate ? "map" : "route", label: alternate ? "Mapa" : "Percurso",
                     kind: .imageBase64, content: data.base64EncodedString(),
                     notes: alternate ? "Confira o mapa antes de sair." : "Revise os dados da trilha e o início da navegação.")
    }
}
