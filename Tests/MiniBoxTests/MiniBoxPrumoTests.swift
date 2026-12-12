import AppKit
import CoreText
import MiniBoxCore
@testable import SnapShotTool
import Testing

@Suite("Prumo · provas de pixels e regras")
struct MiniBoxPrumoTests {
    private typealias Engine = MiniBoxPrumoEngine
    private let window = PrumoWindow(windowID: 17, bundleID: "app.test", title: "Editor")

    private func button(_ fill: Int = 0xE8452B, _ ink: Int? = 0xFFFFFF,
                        width: Int = 240, height: Int = 120) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        func color(_ hex: Int) -> CGColor {
            CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        context.setFillColor(color(fill))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let ink {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Selar", attributes: [
                .font: CTFontCreateWithName("Helvetica-Bold" as CFString, 30, nil),
                .foregroundColor: color(ink)
            ]))
            context.textPosition = CGPoint(x: width / 2 - 36, y: height / 2 - 10)
            CTLineDraw(line, context)
        }
        return try #require(context.makeImage())
    }

    @Test func realGlyphContrastAndGate() throws {
        let bad = try button(), fixed = try button(0xC7331F), mint = try button(0x34D399, 0x071013)
        let rect = CGRect(x: 0, y: 0, width: 240, height: 120)
        for (image, ratio) in [(bad, 3.9494), (fixed, 5.3548), (mint, 9.9983)] {
            let value = try #require(Engine.measureContrast(in: image, region: rect))
            #expect(abs(value - ratio) <= 0.25)
        }
        guard case let .sealed(rule) = Engine.sealRule(window: window, metric: .minContrast(), in: bad, scaleFactor: 2),
              case let .rejectedAlreadyPassing(value) = Engine.sealRule(window: window, metric: .minContrast(),
                                                                          in: fixed, scaleFactor: 2) else {
            Issue.record("Só a imagem que falha pode ser selada")
            return
        }
        #expect(Engine.evaluate(rule: rule, against: fixed, scaleFactor: 2) == .passed(measured: value, target: 4.5))
        let png = try #require(AnnotationRenderer.pngData(from: bad))
        let proof = try rule.handoff(crop: bad, png: png, url: URL(fileURLWithPath: "/tmp/prova.png"), note: "Ação")
        let brief = try #require(proof.initialInstruction)
        #expect(brief.contains("3,95:1") && brief.contains("4,50:1") && brief.contains("/tmp/prova.png"))
        #expect(proof.pngData == png && brief.contains("\"metric\":\"minContrast\""))
    }

    @Test func sizeUsesRecapturedEdgesAndRejectsMissingPixels() throws {
        let bad = try button(), fixed = try button(width: 180, height: 80)
        let blank = try button(0xFFFFFF, nil, width: 400, height: 200)
        let context = try #require(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(blank, in: CGRect(x: 0, y: 0, width: 400, height: 200))
        context.draw(bad, in: CGRect(x: 16, y: 60, width: 240, height: 120))
        let original = try #require(context.makeImage())
        context.draw(blank, in: CGRect(x: 0, y: 0, width: 400, height: 200))
        context.draw(fixed, in: CGRect(x: 16, y: 100, width: 180, height: 80))
        let capture = try #require(context.makeImage())
        for (metric, vertical, measured) in [(PrumoMetric.maxHeightPt(44), true, 40.0), (.maxWidthPt(100), false, 90.0)] {
            guard case let .sealed(rule) = Engine.sealRule(window: window, metric: metric, in: bad, scaleFactor: 2) else {
                Issue.record("A medida original excede a meta")
                return
            }
            var anchor = PrumoAnchor(window: window, windowSize: CGSize(width: 200, height: 100),
                                     rect: CGRect(x: 8, y: 10, width: 120, height: 60))
            anchor.edge = .init(crop: bad, vertical: vertical)
            let unchanged = try #require(anchor.crop(in: original, scale: 2, metric: metric))
            #expect(Engine.evaluate(rule: rule, against: unchanged, scaleFactor: 2) == .failed(measured: rule.measured, target: metric.target))
            let crop = try #require(anchor.crop(in: capture, scale: 2, metric: metric))
            #expect(Engine.evaluate(rule: rule, against: crop, scaleFactor: 2) == .passed(measured: measured, target: metric.target))
            #expect(anchor.crop(in: blank, scale: 2, metric: metric) == nil)
            for missing in [nil, blank] {
                guard case .unmeasured = Engine.evaluate(rule: rule, against: missing, scaleFactor: 2) else {
                    Issue.record("Sem alvo não pode passar")
                    return
                }
            }
        }
        #expect(Engine.measureSize(in: bad, region: .zero, scaleFactor: 2) == nil)
        #expect(Engine.measureContrast(in: blank, region: CGRect(x: 0, y: 0, width: 60, height: 40)) == nil)
        #expect(Engine.measure(.minWidthPt(140), in: bad, scaleFactor: 2) == .failed(measured: 120, target: 140))
    }

    @Test @MainActor func replacementAndExpiry() throws {
        let store = PrumoRuleStore()
        let start = Date(timeIntervalSince1970: 1234)
        let image = try button()
        for metric in [PrumoMetric.maxHeightPt(44), .minWidthPt(140)] {
            guard case let .sealed(rule) = Engine.sealRule(window: window, metric: metric, in: image,
                                                          scaleFactor: 2, now: start) else {
                Issue.record("Regra ausente")
                return
            }
            store.replace(with: rule)
        }
        #expect(store.activeRules(at: start.addingTimeInterval(8 * 3600)).map(\.metric) == [.minWidthPt(140)])
        #expect(store.activeRules(at: start.addingTimeInterval(24 * 3600)).isEmpty)
    }
}
