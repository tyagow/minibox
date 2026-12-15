import AppKit
import CoreGraphics
import Foundation
@testable import MiniBoxCore
@testable import PrismTool
import SwiftUI
import Testing

/// The Estúdio thumbnails never show an empty box while they load, and the two compare buttons differ in glyph and tooltip.
@Suite("Image Studio · Thumbnail placeholder and compare buttons")
@MainActor
struct ImageStudioThumbAndCompareTests {
    // MARK: Thumbnails

    @Test("A thumbnail is loading until its picture is there; the picture wins; a picture that cannot be read fails")
    func thumbnailPhases() {
        #expect(StudioThumbnail.phase(hasImage: false, failed: false) == .loading)
        #expect(StudioThumbnail.phase(hasImage: true, failed: false) == .loaded)
        #expect(StudioThumbnail.phase(hasImage: false, failed: true) == .failed)
        #expect(StudioThumbnail.phase(hasImage: true, failed: true) == .loaded)
    }

    @Test("While it loads, the thumbnail draws a lit tile, opaque edge to edge, never an empty frame")
    func placeholderIsNeverEmpty() throws {
        for size in [CGSize(width: 76, height: 50), CGSize(width: 44, height: 44)] {
            // A fresh cache and id each time: a load started by one render fills the cache off the main thread.
            let cache = ImageStudioThumbnailCache()
            let id = UUID()
            // Drawn at once, before any load can finish: the thumbnail as it first appears.
            let pixels = try Self.pixels(StudioThumbnail(source: .data(id, Self.solidPNG(red: 1)), cache: cache), size: size)
            #expect(pixels.minAlpha == 255, "a transparent pixel is a hole in the thumbnail at \(size)")
            // The tile is lighter than the inset glass it sits on, so it reads as a picture to come, not a hole.
            let inset = StudioDusk.insetSRGB
            let insetLuma = 0.2126 * inset.r + 0.7152 * inset.g + 0.0722 * inset.b
            #expect(pixels.meanLuma > insetLuma + 0.06, "placeholder luma \(pixels.meanLuma) vs inset \(insetLuma)")
            #expect(pixels.maxLuma - pixels.minLuma > 0.02, "the placeholder is one flat color at \(size)")
            #expect(pixels.center.r < 0.5, "the picture is not loaded yet, so it is not drawn at \(size)")
        }
    }

    @Test("Once the picture is in the cache, the thumbnail draws it instead of the placeholder")
    func loadedPictureReplacesPlaceholder() throws {
        let cache = ImageStudioThumbnailCache()
        let id = UUID()
        let data = Self.solidPNG(red: 1)
        let image = try #require(ImageStudioThumbnailCache.makeThumbnail(data: data))
        cache.store(image, id: id)
        let pixels = try Self.pixels(StudioThumbnail(source: .data(id, data), cache: cache), size: CGSize(width: 76, height: 50))
        #expect(pixels.center.r > 0.9 && pixels.center.g < 0.15 && pixels.center.b < 0.15, "center \(pixels.center)")
        #expect(pixels.minAlpha == 255)
    }

    @Test("Loading reads the picture and fills the cache; a picture that cannot be read leaves the failed phase")
    func loadFillsCacheOrFails() async throws {
        let cache = ImageStudioThumbnailCache()
        let good = UUID(), bad = UUID()
        let image = await StudioThumbnail.loadImage(.data(good, Self.solidPNG(red: 1)), cache: cache)
        #expect(image != nil)
        #expect(cache.cached(good) != nil)
        let broken = await StudioThumbnail.loadImage(.data(bad, Data("not a picture".utf8)), cache: cache)
        #expect(broken == nil)
        #expect(StudioThumbnail.phase(hasImage: broken != nil, failed: broken == nil) == .failed)
    }

    @Test("A library thumbnail loads from a fresh cache, as on the first open after a restart")
    func libraryThumbnailLoadsOnFirstOpen() async throws {
        let root = TestScratchFolder.make("w16o-thumb")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = ImageStudioLibrary(root: root, thumbnails: ImageStudioThumbnailCache()) { url in
            try FileManager.default.removeItem(at: url)
            return nil
        }
        let item = try library.add(imageData: Self.solidPNG(red: 1), label: "Original", model: "Arquivo", origin: .imported)
        await library.waitForThumbnails()
        let fresh = ImageStudioThumbnailCache()
        #expect(fresh.cached(item.id) == nil)
        let image = await StudioThumbnail.loadImage(.library(library, item), cache: fresh)
        #expect(image != nil)
        #expect(fresh.cached(item.id) != nil)
    }

    @Test("The sheen sweeps across over time and stands still in the middle under Reduce Motion")
    func sheenRespectsReduceMotion() {
        let times: [Double] = [0, 0.4, 0.9, 1.3, 7.7]
        let moving = Set(times.map { StudioThumbnailPlaceholder.sheenCenter(at: $0, reduceMotion: false) })
        #expect(moving.count == times.count)
        #expect(moving.allSatisfy { $0 >= -0.5 && $0 <= 1.5 })
        #expect(times.allSatisfy { StudioThumbnailPlaceholder.sheenCenter(at: $0, reduceMotion: true) == 0.5 })
    }

    // MARK: Compare buttons

    @Test("The two compare modes have different glyphs and different tooltips")
    func compareModesDiffer() {
        let modes = ImageStudioCompareMode.allCases
        #expect(modes.count == 2)
        #expect(Set(modes.map(\.glyphName)).count == 2)
        #expect(Set(modes.map(\.tooltip)).count == 2)
        #expect(modes.allSatisfy { !$0.tooltip.isEmpty })
        #expect(ImageStudioCompareMode.beforeAfter.tooltip.lowercased().contains("antes e depois"))
        #expect(ImageStudioCompareMode.sideBySide.tooltip.lowercased().contains("lado a lado"))
    }

    @Test("The two drawn glyphs look different at 16 pt: their shapes share less than three quarters of their ink")
    func compareGlyphsLookDifferent() throws {
        let size = CGSize(width: 24, height: 24)
        func ink(_ mode: ImageStudioCompareMode) throws -> [Bool] {
            let view = ImageStudioCompareGlyph(mode: mode, color: .white, width: 16).frame(width: size.width, height: size.height)
            return try Self.pixels(view, size: size, scale: 3).alpha.map { $0 > 96 }
        }
        let wipe = try ink(.beforeAfter), panes = try ink(.sideBySide)
        let both = zip(wipe, panes).filter { $0 && $1 }.count
        let either = zip(wipe, panes).filter { $0 || $1 }.count
        #expect(either > 0)
        let overlap = Double(both) / Double(either)
        #expect(overlap < 0.75, "the glyphs overlap \(overlap)")
        // The wipe's divider stands out above and below its frame; the panes stay inside theirs.
        let columns = Int(size.width * 3)
        func inkedRows(_ ink: [Bool]) -> Int { stride(from: 0, to: ink.count, by: columns).filter { ink[$0..<$0 + columns].contains(true) }.count }
        #expect(inkedRows(wipe) > inkedRows(panes) + 6, "wipe rows \(inkedRows(wipe)), panes rows \(inkedRows(panes))")
    }

    @Test("One compare mode at a time: turning one on turns the other off, and a second click turns it off")
    func compareModesAreExclusive() throws {
        let context = CompareContext()
        defer { context.tearDown() }
        let state = try context.state()
        #expect(!state.isCompareModeOn(.beforeAfter) && !state.isCompareModeOn(.sideBySide))
        state.toggleCompareMode(.beforeAfter)
        #expect(state.isCompareModeOn(.beforeAfter) && !state.isCompareModeOn(.sideBySide))
        state.toggleCompareMode(.sideBySide)
        #expect(state.isCompareModeOn(.sideBySide) && !state.isCompareModeOn(.beforeAfter))
        #expect(!state.isComparingBeforeAfter)
        // Antes e depois from Lado a lado used to set a flag the screen ignored; now it switches.
        state.toggleCompareMode(.beforeAfter)
        #expect(state.isCompareModeOn(.beforeAfter) && !state.pro.isSideBySide)
        state.toggleCompareMode(.beforeAfter)
        #expect(!state.isCompareModeOn(.beforeAfter) && !state.isCompareModeOn(.sideBySide))
    }

    @Test("The compare mode on screen looks selected: its button draws an accent face the other does not")
    func selectedCompareButtonLooksSelected() async throws {
        _ = NSApplication.shared
        let size = CGSize(width: 60, height: 44)
        func render(_ isOn: Bool) async throws -> PixelStats {
            let view = StudioCompareButton(mode: .sideBySide, isOn: isOn) {}
                .frame(width: size.width, height: size.height)
                .background(Color.black)
                .environment(\.colorScheme, .dark)
            return try await Self.hostedPixels(view, size: size)
        }
        let off = try await render(false), on = try await render(true)
        // The accent is violet: more blue than green. On lifts the blue of the face clearly above off.
        #expect(on.meanBlue > off.meanBlue + 0.03, "on \(on.meanBlue) off \(off.meanBlue)")
    }

    // MARK: Helpers

    struct PixelStats {
        var alpha: [UInt8]
        var minAlpha: UInt8
        var meanLuma: Double
        var minLuma: Double
        var maxLuma: Double
        var meanBlue: Double
        var center: (r: Double, g: Double, b: Double)
    }

    static func pixels(_ view: some View, size: CGSize, scale: CGFloat = 2) throws -> PixelStats {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        renderer.scale = scale
        let image = try #require(renderer.cgImage)
        return try stats(image)
    }

    static func hostedPixels(_ view: some View, size: CGSize) async throws -> PixelStats {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        window.close()
        return try stats(try #require(rep.cgImage))
    }

    /// Reads `image` as straight RGBA in sRGB.
    static func stats(_ image: CGImage) throws -> PixelStats {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        #expect(drawn)
        var alpha: [UInt8] = [], lumaSum = 0.0, minLuma = 1.0, maxLuma = 0.0, blueSum = 0.0
        for index in 0..<(width * height) {
            let r = Double(bytes[index * 4]) / 255, g = Double(bytes[index * 4 + 1]) / 255, b = Double(bytes[index * 4 + 2]) / 255
            let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
            alpha.append(bytes[index * 4 + 3])
            lumaSum += luma
            blueSum += b
            minLuma = min(minLuma, luma)
            maxLuma = max(maxLuma, luma)
        }
        let middle = ((height / 2) * width + width / 2) * 4
        let count = Double(width * height)
        return PixelStats(alpha: alpha, minAlpha: alpha.min() ?? 0, meanLuma: lumaSum / count, minLuma: minLuma, maxLuma: maxLuma,
                          meanBlue: blueSum / count,
                          center: (Double(bytes[middle]) / 255, Double(bytes[middle + 1]) / 255, Double(bytes[middle + 2]) / 255))
    }

    /// A one-color picture: red when `red` is 1.
    static func solidPNG(red: CGFloat) -> Data {
        let context = CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: red, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        return ChatImageStudioState.pngData(from: context.makeImage()!)!
    }
}

private final class OfflineCompareTransport: MiniBoxImageHTTPTransport, @unchecked Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.notConnectedToInternet) }
}

@MainActor
private struct CompareContext {
    let suiteName = "minibox.test.w16o.compare.\(UUID().uuidString)"
    let defaults: UserDefaults
    let store: MiniBoxImageProviderStore

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
        store = MiniBoxImageProviderStore(defaults: defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(), environmentProvider: { [:] })
    }

    func tearDown() { defaults.removePersistentDomain(forName: suiteName) }

    /// A picture with one edit, so both compare modes can turn on. No library on disk.
    func state() throws -> ChatImageStudioState {
        let engine = MiniBoxImageGenerationEngine(store: store, transport: OfflineCompareTransport(), pollTimeout: .seconds(5), sleep: { _ in })
        let state = ChatImageStudioState(store: store, engine: engine, defaults: defaults, library: nil)
        state.load(imageData: ImageStudioThumbAndCompareTests.solidPNG(red: 0.2), sourceLabel: "Teste")
        let model = try #require(MiniBoxImageModel.model(id: "gemini-3-pro-image-preview"))
        let original = try #require(state.original)
        state.appendVersion(imageData: ImageStudioThumbAndCompareTests.solidPNG(red: 0.8), prompt: "Mais vermelho", model: model,
                            parentID: original.id)
        #expect(state.canCompare)
        return state
    }
}
