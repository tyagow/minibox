import CoreGraphics
import Foundation
import MiniBoxCore
@testable import SnapShotTool
import Testing

@Suite("SnapShot Handoff Tests", .serialized)
struct SnapShotHandoffTests {

    @Test("MiniBoxHandoff.sendImageForAnalysis receives valid PNG bytes and dimensions from AnnotationRenderer.pngData")
    @MainActor
    func sendImageForAnalysisDeliversValidPNGPayload() throws {
        let width = 320
        let height = 180
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.12, green: 0.22, blue: 0.36, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0.91, green: 0.27, blue: 0.17, alpha: 1))
        ctx.fill(CGRect(x: 40, y: 30, width: 120, height: 80))

        let image = try #require(ctx.makeImage())
        let pngData = try #require(AnnotationRenderer.pngData(from: image))

        let previousHandler = MiniBoxHandoff.shared.onImageForAnalysis
        defer { MiniBoxHandoff.shared.onImageForAnalysis = previousHandler }

        var received: ImageHandoffPayload?
        MiniBoxHandoff.shared.onImageForAnalysis = { payload in
            received = payload
        }

        SnapShotHandoff.askPrism(image)
        let delivered = try #require(received)
        #expect(delivered.pixelWidth == width)
        #expect(delivered.pixelHeight == height)
        #expect(delivered.sourceName == "SnapShot")
        #expect(delivered.pngData == pngData)
        #expect(delivered.pngData.count > 100)
        // Verify PNG magic signature: 89 50 4E 47
        #expect(Array(delivered.pngData.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])
    }

    @Test("MiniBoxHandoff.sendImageForAnalysis returns false when no Prism handler is registered")
    @MainActor
    func sendImageForAnalysisReturnsFalseWhenDisabled() throws {
        let previousHandler = MiniBoxHandoff.shared.onImageForAnalysis
        defer { MiniBoxHandoff.shared.onImageForAnalysis = previousHandler }

        MiniBoxHandoff.shared.onImageForAnalysis = nil
        #expect(!MiniBoxHandoff.shared.canAnalyzeImages)

        let payload = ImageHandoffPayload(
            pngData: Data([0x89, 0x50, 0x4E, 0x47]),
            pixelWidth: 16,
            pixelHeight: 16,
            sourceName: "SnapShot"
        )
        #expect(!MiniBoxHandoff.shared.sendImageForAnalysis(payload))
    }

    @Test("Ticker receives only confirmed, edited text and never the capture")
    @MainActor
    func tickerConfirmation() throws {
        let previous = MiniBoxHandoff.shared.onBroadcastToTicker
        defer { MiniBoxHandoff.shared.onBroadcastToTicker = previous }
        var received: [MiniBoxEntity] = []
        MiniBoxHandoff.shared.onBroadcastToTicker = { received.append($0) }

        #expect(!SnapShotHandoff.sendToTicker(confirmedText: nil))
        #expect(!SnapShotHandoff.sendToTicker(confirmedText: " \n "))
        #expect(received.isEmpty)
        #expect(SnapShotHandoff.sendToTicker(confirmedText: " Revisado\nà mão "))
        #expect(received.count == 1)
        let entity = try #require(received.first)
        #expect(entity.kind == .text && entity.sourceAppID == "snapshot")
        #expect(entity.text == "Revisado\nà mão" && entity.pngData == nil)
    }

    @Test("CaptureToolbarState exposes onAskPrism callback")
    @MainActor
    func toolbarStateInvokesAskPrismCallback() {
        let state = CaptureToolbarState()
        var triggered = false
        state.onAskPrism = {
            triggered = true
        }
        state.onAskPrism?()
        #expect(triggered)
    }
}
