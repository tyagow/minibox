import AppKit
import SwiftUI
import Testing
@testable import SnapShotTool

@MainActor
@Suite("Capture with several monitors")
struct CaptureMonitorsTests {
    private static func canvas() throws -> CaptureCanvasView {
        let size = CGSize(width: 640, height: 400)
        let space = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let drawing = try #require(context)
        drawing.setFillColor(CGColor(red: 0.6, green: 0.7, blue: 0.85, alpha: 1))
        drawing.fill(CGRect(origin: .zero, size: size))
        let image = try #require(drawing.makeImage())
        let screen = try #require(NSScreen.screens.first)
        let display = CapturedDisplay(screen: screen, displayID: 1, image: image, scaleFactor: 1)
        return CaptureCanvasView(frame: CGRect(origin: .zero, size: size), capturedDisplay: display, preselectFullScreen: false)
    }

    private static func pixels(_ view: NSView) throws -> Data {
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test("Guides and instructions show only on the monitor with the pointer")
    func guidesFollowThePointer() throws {
        let here = try Self.canvas(), other = try Self.canvas()
        here.currentMousePoint = CGPoint(x: 320, y: 200)
        here.hasPointer = true
        let guided = try Self.pixels(here), plain = try Self.pixels(other)
        #expect(guided != plain)
        here.hasPointer = false
        #expect(try Self.pixels(here) == plain)
        if let folder = ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] {
            try guided.write(to: URL(fileURLWithPath: folder).appendingPathComponent("capture-guides.png"))
        }
    }

    @Test("A click on a monitor without the keyboard starts the selection")
    func firstClickCounts() throws {
        #expect(try Self.canvas().acceptsFirstMouse(for: nil))
    }
}
