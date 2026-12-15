import AppKit
import CoreGraphics
import Foundation
@testable import MiniBoxCore
@testable import PrismTool
import SwiftUI
import Testing

/// Pictures of the Estúdio thumbnails and compare buttons: the window and the version strip while the thumbnails load and
/// once loaded, the floating library, and the two compare buttons up close (3×) in each mode. 1440×900 and 1024×700, text
/// 1.0× and 1.44×, and an 860×700 window for the slim strip and the floating library. Runs only with `W16O_DIR` set; never in the normal suite. Invented content only: drawn landscapes in a
/// temporary library, no user data.
@Suite("Image Studio · Thumbnail and compare pictures")
@MainActor
struct ImageStudioThumbRenderTests {
    @Test("Renders loading and loaded thumbnails and the compare buttons when W16O_DIR is set")
    func renderThumbsAndCompare() async throws {
        guard let dir = ProcessInfo.processInfo.environment["W16O_DIR"], !dir.isEmpty else { return }
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for size in [CGSize(width: 1440, height: 900), CGSize(width: 1024, height: 700)] {
            for text in [1.0, 1.44] {
                let tag = "\(Int(size.width))x\(Int(size.height))-\(text == 1 ? "1.0x" : "1.44x")"
                try await renderWindow(size: size, text: text, tag: tag, folder: folder)
                try await renderStrip(text: text, tag: tag, folder: folder)
                try await renderCompareButtons(text: text, tag: tag, folder: folder)
            }
        }
        // Below 900 pt the library is the slim strip, with the full library floating over the canvas on demand.
        let narrow = CGSize(width: 860, height: 700)
        for text in [1.0, 1.44] {
            for peeking in [false, true] {
                let tag = "860x700-\(text == 1 ? "1.0x" : "1.44x")"
                try await renderWindow(size: narrow, text: text, tag: tag, folder: folder, peeking: peeking)
            }
        }
    }

    /// The whole window, first while every thumbnail is still loading (drawn before any load can finish), then loaded.
    /// `peeking` opens the floating library over the canvas (a narrow window only).
    private func renderWindow(size: CGSize, text: Double, tag: String, folder: URL, peeking: Bool = false) async throws {
        for loaded in [false, true] {
            let context = ThumbRenderContext()
            defer { context.tearDown() }
            let state = try context.studio()
            state.isLibraryPeeking = peeking
            if loaded { await context.library.waitForThumbnails() }
            let view = ChatImageStudioView(state: state, session: nil, drawer: AnyView(Color.clear))
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, .dark)
                .environment(\.miniboxScale, MiniBoxScaleMetrics(text: text))
            let rep = try await Self.render(view, size: size, scale: 1, settle: loaded)
            let name = "\(peeking ? "biblioteca-flutuante" : "janela")-\(loaded ? "carregada" : "carregando")-\(tag).png"
            try rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name))
        }
    }

    /// The version strip alone at 2×, loading and loaded.
    private func renderStrip(text: Double, tag: String, folder: URL) async throws {
        for loaded in [false, true] {
            let context = ThumbRenderContext()
            defer { context.tearDown() }
            let state = try context.studio()
            if loaded { await context.library.waitForThumbnails() }
            let size = CGSize(width: 620 * text, height: 110 * text)
            let view = ImageStudioVersionStrip(state: state, cache: context.library.thumbnails)
                .padding(16)
                .frame(width: size.width, height: size.height)
                .background(ImageStudioBackdrop())
                .environment(\.colorScheme, .dark)
                .environment(\.miniboxScale, MiniBoxScaleMetrics(text: text))
            let rep = try await Self.render(view, size: size, scale: 2, settle: loaded)
            try rep.representation(using: .png, properties: [:])?
                .write(to: folder.appendingPathComponent("faixa-\(loaded ? "carregada" : "carregando")-\(tag).png"))
        }
    }

    /// The trailing end of the strip at 3×, where the two compare buttons sit: Antes/Depois on, then Lado a lado on.
    private func renderCompareButtons(text: Double, tag: String, folder: URL) async throws {
        for mode in ["antes-depois", "lado-a-lado"] {
            let context = ThumbRenderContext()
            defer { context.tearDown() }
            let state = try context.studio()
            await context.library.waitForThumbnails()
            if mode == "antes-depois" { state.isComparingBeforeAfter = true } else { state.pro.isSideBySide = true }
            let stripSize = CGSize(width: 620 * text, height: 110 * text)
            let view = ImageStudioVersionStrip(state: state, cache: context.library.thumbnails)
                .padding(16)
                .frame(width: stripSize.width, height: stripSize.height)
                .background(ImageStudioBackdrop())
                .environment(\.colorScheme, .dark)
                .environment(\.miniboxScale, MiniBoxScaleMetrics(text: text))
            let rep = try await Self.render(view, size: stripSize, scale: 3, settle: true)
            // Two 30 pt-per-text buttons, 12 pt apart, 14 pt of strip padding and the 16 pt margin, with some air.
            let cropWidth = (2 * 30 * text + 12 + 14 + 16 + 20) * 3
            let image = try #require(rep.cgImage)
            let crop = CGRect(x: CGFloat(image.width) - cropWidth, y: 0, width: cropWidth, height: CGFloat(image.height))
            let cut = try #require(image.cropping(to: crop))
            try NSBitmapImageRep(cgImage: cut).representation(using: .png, properties: [:])?
                .write(to: folder.appendingPathComponent("botoes-\(mode)-3x-\(tag).png"))
        }
    }

    /// Draws `view` in an offscreen window. Unsettled, it draws at once, before any thumbnail load can finish.
    static func render(_ view: some View, size: CGSize, scale: CGFloat, settle: Bool) async throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        if settle {
            for _ in 0..<8 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(60))
            }
        }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        window.close()
        return rep
    }
}

private final class OfflineTransport: MiniBoxImageHTTPTransport, @unchecked Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.notConnectedToInternet) }
}

@MainActor
private struct ThumbRenderContext {
    let suiteName = "minibox.test.w16o.\(UUID().uuidString)"
    let defaults: UserDefaults
    let store: MiniBoxImageProviderStore
    let library: ImageStudioLibrary

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
        store = MiniBoxImageProviderStore(defaults: defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(), environmentProvider: { [:] })
        library = ImageStudioLibrary(root: TestScratchFolder.make("w16o-estudio")) { url in
            try FileManager.default.removeItem(at: url)
            return nil
        }
    }

    func tearDown() { defaults.removePersistentDomain(forName: suiteName) }

    /// Eight invented pictures in the library, and one of them open with three edits (Original, v1, v2, v3).
    func studio() throws -> ChatImageStudioState {
        let base = Date(timeIntervalSince1970: 1_797_000_000)
        for seed in 0..<8 {
            try library.add(imageData: InventedScene.png(seed: seed, warmth: 0), label: "Original", model: "Arquivo", origin: .imported,
                            name: "Paisagem \(seed + 1)", createdAt: base.addingTimeInterval(Double(seed) * -3600), favorite: seed == 2)
        }
        let engine = MiniBoxImageGenerationEngine(store: store, transport: OfflineTransport(), pollTimeout: .seconds(5), sleep: { _ in })
        let state = ChatImageStudioState(store: store, engine: engine, defaults: defaults, library: library)
        state.load(imageData: InventedScene.png(seed: 9, warmth: 0), sourceLabel: "Rua ao anoitecer")
        let model = try #require(MiniBoxImageModel.model(id: "gemini-3-pro-image-preview"))
        var parent = try #require(state.original).id
        for step in 1...3 {
            parent = state.appendVersion(imageData: InventedScene.png(seed: 9, warmth: Double(step) / 3), prompt: "Mais quente \(step)",
                                         model: model, parentID: parent).id
        }
        return state
    }
}

/// An invented landscape: a sky whose hue comes from `seed`, a sun, two ridges, a lake and a small tree.
/// `warmth` (0…1) pushes the sky toward sunset, so the versions of one picture differ.
private enum InventedScene {
    static func png(seed: Int, warmth: Double) -> Data {
        let w = 800, h = 500
        let space = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let hue = (Double(seed) * 0.137).truncatingRemainder(dividingBy: 1)
        let top = NSColor(hue: hue, saturation: 0.55, brightness: 0.75, alpha: 1)
            .blended(withFraction: warmth * 0.7, of: NSColor(red: 0.98, green: 0.52, blue: 0.36, alpha: 1))!
        let low = NSColor(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.25, brightness: 0.97, alpha: 1)
            .blended(withFraction: warmth * 0.6, of: NSColor(red: 1, green: 0.84, blue: 0.6, alpha: 1))!
        let sky = CGGradient(colorsSpace: space, colors: [low.cgColor, top.cgColor] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: CGFloat(h) * 0.35), end: CGPoint(x: 0, y: CGFloat(h)), options: [.drawsBeforeStartLocation])
        ctx.setFillColor(NSColor(red: 1, green: 0.93, blue: 0.7, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: 120 + seed * 60, y: 300 - Int(warmth * 80), width: 80, height: 80))
        for index in 0..<2 {
            let shade = NSColor(hue: (hue + 0.45).truncatingRemainder(dividingBy: 1), saturation: 0.45,
                                brightness: index == 0 ? 0.42 : 0.26, alpha: 1)
            let path = CGMutablePath()
            let base = CGFloat(index == 0 ? 250 : 190)
            path.move(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: 0, y: base))
            for step in 0...32 {
                let t = CGFloat(step) / 32
                path.addLine(to: CGPoint(x: t * CGFloat(w), y: base + sin(t * .pi * (1.6 + CGFloat(index)) + CGFloat(seed)) * 55))
            }
            path.addLine(to: CGPoint(x: w, y: 0))
            ctx.addPath(path)
            ctx.setFillColor(shade.cgColor)
            ctx.fillPath()
        }
        ctx.setFillColor(NSColor(hue: hue, saturation: 0.4, brightness: 0.55, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: 90))
        // A tree: a trunk and a round crown.
        ctx.setFillColor(NSColor(white: 0.12, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 560, y: 150, width: 14, height: 80))
        ctx.fillEllipse(in: CGRect(x: 520, y: 210, width: 95, height: 85))
        return ChatImageStudioState.pngData(from: ctx.makeImage()!)!
    }
}
