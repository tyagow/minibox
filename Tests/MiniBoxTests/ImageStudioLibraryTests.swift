import AppKit
import CoreGraphics
import Foundation
import ImageIO
import MiniBoxCore
@testable import PrismTool
import Testing
import UniformTypeIdentifiers

// MARK: - Fixtures

/// Synthetic pictures only: gradients and shapes made in code, never a user file.
enum LibraryFixtures {
    static func png(width: Int = 64, height: Int = 40, hue: CGFloat = 0.6) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colors = [NSColor(hue: hue, saturation: 0.7, brightness: 0.9, alpha: 1).cgColor,
                      NSColor(hue: (hue + 0.2).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.4, alpha: 1).cgColor] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        return ChatImageStudioState.pngData(from: context.makeImage()!)!
    }

    /// Four flat quadrants, top-left red, top-right green, bottom-right blue, bottom-left yellow, to check turns and mirrors.
    static func quadrants(width: Int = 64, height: Int = 40) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = CGFloat(width) / 2, h = CGFloat(height) / 2
        // CoreGraphics is y-up: the top row of the picture is at y = height.
        // sRGB colors: `CGColor(red:green:blue:alpha:)` is Generic RGB and turns pure red into (255, 38, 0).
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(colorSpace: srgb, components: [r, g, b, 1])! }
        let fills: [(CGRect, CGColor)] = [
            (CGRect(x: 0, y: h, width: w, height: h), color(1, 0, 0)),
            (CGRect(x: w, y: h, width: w, height: h), color(0, 1, 0)),
            (CGRect(x: w, y: 0, width: w, height: h), color(0, 0, 1)),
            (CGRect(x: 0, y: 0, width: w, height: h), color(1, 1, 0))
        ]
        for (rect, color) in fills {
            context.setFillColor(color)
            context.fill(rect)
        }
        return ChatImageStudioState.pngData(from: context.makeImage()!)!
    }

    /// The color at a pixel with a top-left origin, as 0...255 RGB.
    static func rgb(_ data: Data, x: Int, y: Int) -> (Int, Int, Int) {
        let image = ImageStudioImageOps.cgImage(from: data)!
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    /// The quadrant color at a pixel: red, green, blue or yellow, within 24 levels.
    static func name(_ data: Data, x: Int, y: Int) -> String {
        let (r, g, b) = rgb(data, x: x, y: y)
        func on(_ v: Int) -> Bool { v >= 231 }
        func off(_ v: Int) -> Bool { v <= 24 }
        switch (r, g, b) {
        case let (r, g, b) where on(r) && off(g) && off(b): return "red"
        case let (r, g, b) where off(r) && on(g) && off(b): return "green"
        case let (r, g, b) where off(r) && off(g) && on(b): return "blue"
        case let (r, g, b) where on(r) && on(g) && off(b): return "yellow"
        default: return "(\(r), \(g), \(b))"
        }
    }

    static func size(_ data: Data) -> CGSize { ChatImageStudioState.pixelSize(of: data) ?? .zero }
}

/// A private folder for one test, removed by `scripts/test.sh` when a test fails before cleaning up.
@MainActor
struct LibraryContext {
    let root: URL
    let trash: URL
    let suiteName: String
    let defaults: UserDefaults
    let store: MiniBoxImageProviderStore

    init() {
        let base = TestScratchFolder.make("estudio")
        root = base.appendingPathComponent("Estudio", isDirectory: true)
        trash = base.appendingPathComponent("Lixo", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        suiteName = "minibox.test.estudio.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        store = MiniBoxImageProviderStore(defaults: defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(), environmentProvider: { [:] })
    }

    /// A library on the same folder, as after a restart. Deletes go to the test's own Lixo folder.
    func library(loader: (@Sendable (URL) throws -> Data)? = nil) -> ImageStudioLibrary {
        let trash = trash
        return ImageStudioLibrary(root: root, thumbnails: ImageStudioThumbnailCache(), trash: { url in
            let target = trash.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }, loader: loader)
    }

    func state(_ library: ImageStudioLibrary) -> ChatImageStudioState {
        ChatImageStudioState(store: store, defaults: defaults, library: library)
    }

    func files(_ folder: URL? = nil) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: (folder ?? root).path)) ?? []).sorted()
    }

    func tearDown() {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
        defaults.removePersistentDomain(forName: suiteName)
    }
}

// MARK: - Persistence

@Suite("Image Studio · Library persistence")
@MainActor
struct ImageStudioLibraryPersistenceTests {
    @Test("Every version is written at creation and comes back after a restart with its family")
    func persistAndReload() async throws {
        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        let library = ctx.library()
        let state = ctx.state(library)
        state.load(imageData: LibraryFixtures.png(hue: 0.1), sourceLabel: "SnapShot · Safari")
        // A capture alone is not written: it may be only a look.
        #expect(library.items.isEmpty)
        let model = try #require(MiniBoxImageModel.model(id: "gemini-3-pro-image-preview"))
        let original = try #require(state.original)
        let v1 = state.appendVersion(imageData: LibraryFixtures.png(hue: 0.3), prompt: "Céu ao anoitecer", model: model, parentID: original.id)
        let v2 = state.appendVersion(imageData: LibraryFixtures.png(hue: 0.5), prompt: "Mais dourado", model: model, parentID: v1.id)

        // Indexed at once: three items, three images, three sidecars. Thumbnails follow off the main thread.
        #expect(library.items.count == 3)
        #expect(ctx.files().filter { $0.hasSuffix(".png") }.count == 3)
        #expect(ctx.files(library.metaFolder).filter { $0.hasSuffix(".json") }.count == 3)
        await library.waitForThumbnails()
        #expect(ctx.files(library.thumbnailFolder).filter { $0.hasSuffix(".jpg") }.count == 3)
        // NSCache may drop an entry under memory pressure, so check the thumbnail can be had without the full picture.
        let v2Item = try #require(library.item(v2.id))
        let thumb = await library.thumbnails.load(id: v2.id, imageURL: URL(fileURLWithPath: "/nonexistent"),
                                                  thumbnailURL: library.thumbnailURL(v2Item.id))
        #expect(thumb != nil)

        // "Restart": a new library and a new state on the same folder.
        let reopened = ctx.library()
        #expect(reopened.items.isEmpty)
        reopened.reloadNow()
        #expect(reopened.isLoaded)
        #expect(Set(reopened.items.map(\.id)) == [original.id, v1.id, v2.id])
        let item2 = try #require(reopened.item(v2.id))
        #expect(item2.parentID == v1.id)
        #expect(item2.lineageID == original.id)
        #expect(item2.prompt == "Mais dourado")
        #expect(item2.model == model.displayName)
        #expect(item2.provider == model.provider.rawValue)
        #expect(item2.origin == .edited)
        #expect(reopened.item(original.id)?.origin == .capture)
        #expect(reopened.item(original.id)?.title == "SnapShot · Safari")

        let fresh = ctx.state(reopened)
        await fresh.open(item2)?.value
        #expect(fresh.versions.map(\.id) == [original.id, v1.id, v2.id])
        #expect(fresh.selectedVersion?.id == v2.id)
        #expect(fresh.compareVersion?.id == v1.id)
        #expect(fresh.selectedVersion?.imageData == v2.imageData)
        // The next edit continues the same family.
        let v3 = fresh.appendLocalVersion(imageData: LibraryFixtures.png(hue: 0.7), title: "Cópia", parentID: v2.id)
        #expect(v3.label == "v3")
        #expect(reopened.item(v3.id)?.lineageID == original.id)
    }

    @Test("A new picture made from a prompt is written as the first of its family")
    func generatedRoot() throws {
        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        let library = ctx.library()
        let state = ctx.state(library)
        let model = try #require(MiniBoxImageModel.model(id: "gpt-image-1.5"))
        let made = state.appendVersion(imageData: LibraryFixtures.png(), prompt: "Uma rua ao anoitecer com chuva", model: model, parentID: nil)
        let item = try #require(library.item(made.id))
        #expect(item.origin == .generated)
        #expect(item.lineageID == made.id)
        #expect(item.title == "Uma rua ao anoitecer com chuva")
    }

    @Test("Atomic write replaces a file in one step, leaves no temporary file, and keeps the target when it fails")
    func atomicWrite() throws {
        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        let url = ctx.root.appendingPathComponent("a.png")
        try ImageStudioLibrary.atomicWrite(Data("um".utf8), to: url)
        try ImageStudioLibrary.atomicWrite(Data("dois".utf8), to: url)
        #expect(try Data(contentsOf: url) == Data("dois".utf8))
        #expect(ctx.files() == ["a.png"])
        #expect(!ctx.files().contains { $0.hasPrefix(".tmp-") })

        // A folder in the way: the rename fails, the folder stays, and no temporary file is left behind.
        let blocked = ctx.root.appendingPathComponent("pasta.png", isDirectory: true)
        try FileManager.default.createDirectory(at: blocked.appendingPathComponent("dentro"), withIntermediateDirectories: true)
        #expect(throws: (any Error).self) { try ImageStudioLibrary.atomicWrite(Data("x".utf8), to: blocked) }
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: blocked.path, isDirectory: &isDirectory) && isDirectory.boolValue)
        let hidden = (try? FileManager.default.contentsOfDirectory(atPath: ctx.root.path)) ?? []
        #expect(!hidden.contains { $0.hasPrefix(".tmp-") })
    }

    @Test("The sidecar round-trips every field and is plain JSON beside the picture")
    func sidecarRoundTrip() throws {
        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        let library = ctx.library()
        let parent = UUID(), lineage = UUID()
        let created = Date(timeIntervalSince1970: 1_797_000_000)
        let item = try library.add(imageData: LibraryFixtures.png(width: 80, height: 50), label: "v2", prompt: "Luz dourada", model: "Gemini 3 Pro",
                                   provider: "gemini", ratio: "16:9", parentID: parent, lineageID: lineage, origin: .edited,
                                   name: "Rua ao anoitecer", createdAt: created, favorite: true)
        let json = try Data(contentsOf: library.sidecarURL(item.id))
        let decoded = try ImageStudioLibrary.decoder.decode(ImageStudioLibraryItem.self, from: json)
        #expect(decoded == item)
        let object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        for key in ["prompt", "model", "ratio", "parentID", "lineageID", "createdAt", "favorite", "name", "fileName", "label"] {
            #expect(object[key] != nil, "missing \(key)")
        }
        #expect(object["ratio"] as? String == "16:9")
        #expect(decoded.pixelWidth == 80 && decoded.pixelHeight == 50)
        #expect(decoded.fileName == "Rua ao anoitecer.png")
        #expect(decoded.sha256 == ImageStudioLibrary.sha256(LibraryFixtures.png(width: 80, height: 50)))

        // Milliseconds are kept, and a date without them still reads.
        let precise = Date(timeIntervalSince1970: 1_797_000_000.123)
        var copy = item
        copy.createdAt = precise
        let again = try ImageStudioLibrary.decoder.decode(ImageStudioLibraryItem.self, from: ImageStudioLibrary.encoder.encode(copy))
        #expect(abs(again.createdAt.timeIntervalSince(precise)) < 0.001)
        var legacy = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        legacy["createdAt"] = "2026-12-10T10:00:00Z"
        let old = try ImageStudioLibrary.decoder.decode(ImageStudioLibraryItem.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(old.createdAt == ISO8601DateFormatter().date(from: "2026-12-10T10:00:00Z"))
    }

    @Test("A family made in the same instant keeps parent before child and v1 before v2")
    func familyOrderOnTies() {
        let at = Date(timeIntervalSince1970: 1_797_000_000)
        let root = ImageStudioLibraryItem(fileName: "a.png", label: "Original", model: "x", createdAt: at, origin: .capture, pixelWidth: 1, pixelHeight: 1)
        var v1 = ImageStudioLibraryItem(fileName: "b.png", label: "v1", model: "x", createdAt: at, origin: .edited, pixelWidth: 1, pixelHeight: 1)
        v1.parentID = root.id
        var v2 = ImageStudioLibraryItem(fileName: "c.png", label: "v2", model: "x", createdAt: at, origin: .edited, pixelWidth: 1, pixelHeight: 1)
        v2.parentID = v1.id
        var v3 = ImageStudioLibraryItem(fileName: "d.png", label: "v3", model: "x", createdAt: at, origin: .edited, pixelWidth: 1, pixelHeight: 1)
        v3.parentID = v1.id
        for shuffled in [[v3, v2, v1, root], [v2, root, v3, v1], [v1, v3, root, v2]] {
            #expect(ImageStudioLibrary.familyOrder(shuffled).map(\.label) == ["Original", "v1", "v2", "v3"])
        }
    }

    @Test("Pictures already in the folder are listed, indexed once, and count as saved")
    func importExistingFolder() throws {
        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        try LibraryFixtures.png(hue: 0.2).write(to: ctx.root.appendingPathComponent("Estudio 2026-12-10 at 10.00.00 v1.png"))
        try LibraryFixtures.png(width: 30, height: 30, hue: 0.8).write(to: ctx.root.appendingPathComponent("Antiga.png"))
        try Data("não é imagem".utf8).write(to: ctx.root.appendingPathComponent("leia-me.txt"))
        try FileManager.default.createDirectory(at: ctx.root.appendingPathComponent("Exportadas"), withIntermediateDirectories: true)
        try LibraryFixtures.png().write(to: ctx.root.appendingPathComponent("Exportadas/copia.png"))

        let library = ctx.library()
        library.reloadNow()
        #expect(library.items.count == 2)
        #expect(library.items.allSatisfy { $0.origin == .folder && $0.isSaved })
        #expect(Set(library.items.map(\.title)) == ["Estudio 2026-12-10 at 10.00.00 v1", "Antiga"])
        #expect(ctx.files(library.metaFolder).filter { $0.hasSuffix(".json") }.count == 2)

        // Idempotent: a second scan and a restart keep the same ids.
        let ids = Set(library.items.map(\.id))
        library.reloadNow()
        let again = ctx.library()
        again.reloadNow()
        #expect(Set(library.items.map(\.id)) == ids)
        #expect(Set(again.items.map(\.id)) == ids)
        #expect(ctx.files(library.metaFolder).filter { $0.hasSuffix(".json") }.count == 2)
    }

    @Test("Import copies an outside file once; the same picture again returns the same item")
    func importOutsideFileOnce() async throws {
        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        let outside = ctx.trash.deletingLastPathComponent().appendingPathComponent("Praia.png")
        try LibraryFixtures.png(hue: 0.55).write(to: outside)
        let library = ctx.library()
        let state = ctx.state(library)
        let first = state.importImages([outside])
        await state.waitForOpen()
        let second = library.importFiles([outside])
        #expect(first.count == 1 && second.count == 1)
        #expect(first.first?.id == second.first?.id)
        #expect(library.items.count == 1)
        #expect(first.first?.origin == .imported)
        #expect(first.first?.title == "Praia")
        #expect(state.selectedVersion?.id == first.first?.id)
        #expect(FileManager.default.fileExists(atPath: outside.path), "the source file stays where it was")
        #expect(throws: ImageStudioLibraryError.notAnImage) { try library.importData(Data("x".utf8), name: "x") }
    }

    @Test("Delete moves to the Trash and leaves the canvas; Desfazer brings the file, the sidecar and the canvas back")
    func deleteTrashUndo() async throws {
        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        let library = ctx.library()
        let state = ctx.state(library)
        let model = try #require(MiniBoxImageModel.model(id: "gemini-2.5-flash-image"))
        let root = state.appendVersion(imageData: LibraryFixtures.png(hue: 0.1), prompt: "Montanha", model: model, parentID: nil)
        let v1 = state.appendVersion(imageData: LibraryFixtures.png(hue: 0.4), prompt: "Neve", model: model, parentID: root.id)
        let file = library.imageURL(try #require(library.item(v1.id)))

        state.deleteSelected()
        let receipt = try #require(state.lastReceipt)
        #expect(receipt.ids == [v1.id])
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(FileManager.default.fileExists(atPath: receipt.entries[0].trashedURL.path))
        #expect(!FileManager.default.fileExists(atPath: library.sidecarURL(v1.id).path))
        #expect(library.item(v1.id) == nil)
        #expect(state.versions.map(\.id) == [root.id])
        #expect(state.selectedVersion?.id == root.id, "the parent takes the canvas")
        let afterDelete = ctx.library()
        afterDelete.reloadNow()
        #expect(afterDelete.item(v1.id) == nil)

        state.undoDelete(receipt)
        await state.waitForOpen()
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(FileManager.default.fileExists(atPath: library.sidecarURL(v1.id).path))
        #expect(library.item(v1.id)?.prompt == "Neve")
        #expect(state.selectedVersion?.id == v1.id)
        #expect(state.versions.map(\.id) == [root.id, v1.id])
        let afterUndo = ctx.library()
        afterUndo.reloadNow()
        #expect(afterUndo.item(v1.id) != nil)

        // A picture deleted before its thumbnail is made leaves no thumbnail file behind.
        let quick = try library.add(imageData: LibraryFixtures.png(hue: 0.9), label: "Original", model: "x", origin: .imported)
        _ = library.delete([quick.id])
        await library.waitForThumbnails()
        #expect(!FileManager.default.fileExists(atPath: library.thumbnailURL(quick.id).path))

        // Deleting the last picture empties the canvas.
        state.delete([root.id, v1.id])
        #expect(state.selectedVersion == nil)
        #expect(library.items.isEmpty)
    }

    @Test("Favorite, rename and saved survive a restart; rename renames the file too")
    func favoriteRenameSaved() async throws {
        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        let library = ctx.library()
        let state = ctx.state(library)
        _ = state.importImageData(LibraryFixtures.png(), name: "Foto")
        await state.waitForOpen()
        state.toggleFavorite()
        state.renameSelected("Rua: ao / anoitecer")
        let url = try #require(state.exportSelected())
        #expect(url.deletingLastPathComponent().lastPathComponent == "Exportadas")
        let item = try #require(state.selectedItem)
        #expect(item.favorite)
        #expect(item.name == "Rua ao anoitecer")
        #expect(item.fileName == "Rua ao anoitecer.png")
        #expect(FileManager.default.fileExists(atPath: library.imageURL(item).path))
        #expect(item.isSaved)
        let reopened = ctx.library()
        reopened.reloadNow()
        #expect(reopened.items.map(\.title) == ["Rua ao anoitecer"])
        #expect(reopened.items.first?.favorite == true && reopened.items.first?.isSaved == true)
    }

    @Test("Export writes PNG, JPEG and HEIC at 1x, 2x and Original sizes")
    func exportFormatsAndScales() throws {
        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        let library = ctx.library()
        let item = try library.importData(LibraryFixtures.png(width: 120, height: 80), name: "Teste")
        for (format, type) in [(ImageStudioExportFormat.png, UTType.png), (.jpeg, .jpeg), (.heic, .heic)] {
            for (scale, size) in [(ImageStudioExportScale.oneX, CGSize(width: 60, height: 40)), (.twoX, CGSize(width: 240, height: 160)),
                                  (.original, CGSize(width: 120, height: 80))] {
                let url = try library.export(item, format: format, scale: scale)
                let data = try Data(contentsOf: url)
                let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
                #expect(CGImageSourceGetType(source) as String? == type.identifier)
                #expect(LibraryFixtures.size(data) == size, "\(format) \(scale)")
                #expect(url.pathExtension == format.fileExtension)
            }
        }
        #expect(library.item(item.id)?.isSaved == true)
        #expect(ctx.files(library.exportFolder).count == 9)
    }
}

// MARK: - Opening a family

@Suite("Image Studio · Opening a family off the main actor")
@MainActor
struct ImageStudioOpenFamilyTests {
    /// A fake disk: counts reads and main-thread reads, takes `delay` a file, and holds any file the test names until it lets go.
    final class Disk: @unchecked Sendable {
        private let lock = NSLock()
        private var all = 0, onMain = 0
        private var held: Set<String> = []
        let delay: TimeInterval
        init(delay: TimeInterval = 0) { self.delay = delay }

        var counts: (all: Int, onMain: Int) { lock.lock(); defer { lock.unlock() }; return (all, onMain) }
        func hold(_ item: ImageStudioLibraryItem) { lock.lock(); held.insert(item.fileName); lock.unlock() }
        func release() { lock.lock(); held.removeAll(); lock.unlock() }
        private func isHeld(_ url: URL) -> Bool { lock.lock(); defer { lock.unlock() }; return held.contains(url.lastPathComponent) }

        var loader: @Sendable (URL) throws -> Data {
            { [self] url in
                lock.lock(); all += 1; if Thread.isMainThread { onMain += 1 }; lock.unlock()
                if delay > 0 { Thread.sleep(forTimeInterval: delay) }
                // Never wait on the main thread: a regression would fail the counts instead of hanging the run.
                while !Thread.isMainThread, isHeld(url) { Thread.sleep(forTimeInterval: 0.005) }
                return try Data(contentsOf: url)
            }
        }
    }

    /// Root + edits, each made from the one before.
    static func family(_ library: ImageStudioLibrary, count: Int) throws -> [ImageStudioLibraryItem] {
        var made: [ImageStudioLibraryItem] = []
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        for index in 0..<count {
            made.append(try library.add(imageData: LibraryFixtures.png(hue: Double(index) / Double(count)), label: index == 0 ? "Original" : "v\(index)",
                                        model: "x", parentID: made.last?.id, origin: index == 0 ? .imported : .edited,
                                        createdAt: start.addingTimeInterval(Double(index))))
        }
        return made
    }

    /// Waits on the main actor, a few milliseconds at a time, until `condition` holds.
    static func until(_ condition: () -> Bool) async throws {
        while !condition() { try await Task.sleep(for: .milliseconds(5)) }
    }

    @Test("Opening a 40-version family on a slow disk reads nothing on the main actor, then shows all 40 in order")
    func fortyVersionsStayOffMain() async throws {
        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        let made = try Self.family(ctx.library(), count: 40)
        // 60 ms a file: on the main actor, these 40 reads would freeze the window for 2.4 s.
        let disk = Disk(delay: 0.06)
        let library = ctx.library(loader: disk.loader)
        library.reloadNow()
        let state = ctx.state(library)
        let clicked = try #require(library.item(made[29].id))

        let before = Date()
        let task = try #require(state.open(clicked))
        let callTime = Date().timeIntervalSince(before)
        // Not a speed test: 40 reads of 60 ms on this actor would take 2.4 s. A loaded Mac may take a few tenths for the call itself.
        #expect(callTime < 1.5, "open returns before any file is read (took \(callTime) s)")
        #expect(state.versions.isEmpty && disk.counts.all == 0, "nothing was read during the call")

        // The main actor keeps running other work while the disk is busy.
        var beats = 0
        var finished = false
        let waiter = Task { await task.value; finished = true }
        while !finished {
            try await Task.sleep(for: .milliseconds(5))
            beats += 1
        }
        await waiter.value
        #expect(Date().timeIntervalSince(before) > 2.3, "the slow disk really took its time")
        #expect(disk.counts.all == 40 && disk.counts.onMain == 0, "every file was read off the main thread: \(disk.counts)")
        #expect(beats >= 3, "the main actor kept beating while the family loaded (\(beats) beats)")
        #expect(state.versions.map(\.id) == made.map(\.id))
        #expect(state.selectedVersion?.id == clicked.id)
        #expect(state.selectedVersion?.imageData == LibraryFixtures.png(hue: 29.0 / 40.0))
    }

    @Test("The clicked picture comes first; a slow one shows its thumbnail with Abrindo…, a newer click wins")
    func clickedFirstPlaceholderAndNewestWins() async throws {
        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        let made = try Self.family(ctx.library(), count: 3)
        let other = try ctx.library().add(imageData: LibraryFixtures.png(hue: 0.95), label: "Original", model: "x", origin: .imported)
        let disk = Disk()
        let library = ctx.library(loader: disk.loader)
        library.reloadNow()
        let state = ctx.state(library)
        state.placeholderDelay = .zero

        // A first click overtaken by a second one never reaches the canvas; the slow one shows its thumbnail meanwhile.
        let staleItem = try #require(library.item(made[1].id))
        let otherItem = try #require(library.item(other.id))
        disk.hold(staleItem)
        disk.hold(otherItem)
        let stale = try #require(state.open(staleItem))
        let task = try #require(state.open(otherItem))
        try await Self.until { state.openingItem != nil }
        #expect(state.openingItem?.id == other.id, "the slow picture shows as a thumbnail")
        #expect(state.versions.isEmpty)
        disk.release()
        await stale.value
        await task.value
        #expect(state.openingItem == nil)
        #expect(state.versions.map(\.id) == [other.id])
        #expect(state.selectedVersion?.id == other.id)

        // The clicked picture is on the canvas, alone, before the rest of its family.
        let lastItem = try #require(library.item(made[2].id))
        disk.hold(try #require(library.item(made[0].id)))
        let family = try #require(state.open(lastItem))
        try await Self.until { state.selectedVersion?.id == made[2].id }
        #expect(state.versions.map(\.id) == [made[2].id])
        disk.release()
        await family.value
        #expect(state.versions.map(\.id) == made.map(\.id))
        #expect(state.selectedVersion?.id == made[2].id, "the rest of the family arrives without moving the selection")

        // A missing file says so and leaves no placeholder behind.
        let lost = try #require(library.item(made[0].id))
        let fresh = ctx.state(library)
        fresh.placeholderDelay = .zero
        try FileManager.default.removeItem(at: library.imageURL(lost))
        await fresh.open(lost)?.value
        await Task.yield()
        #expect(fresh.openingItem == nil)
        #expect(fresh.lastError == ImageStudioLibraryError.missingFile.errorDescription)
    }
}

// MARK: - Local edits

@Suite("Image Studio · Crop, turn, mirror, size")
@MainActor
struct ImageStudioLocalEditTests {
    @Test("Turns swap the size and move the corners the right way")
    func rotate() throws {
        let source = LibraryFixtures.quadrants()
        let clockwise = try #require(ImageStudioImageOps.apply(.rotate(clockwise: true), to: source))
        #expect(LibraryFixtures.size(clockwise) == CGSize(width: 40, height: 64))
        // Clockwise: the red top-left goes to the top-right.
        #expect(LibraryFixtures.name(clockwise, x: 36, y: 3) == "red")
        #expect(LibraryFixtures.name(clockwise, x: 3, y: 3) == "yellow")
        let counter = try #require(ImageStudioImageOps.apply(.rotate(clockwise: false), to: source))
        #expect(LibraryFixtures.size(counter) == CGSize(width: 40, height: 64))
        #expect(LibraryFixtures.name(counter, x: 3, y: 60) == "red")
    }

    @Test("Mirrors keep the size and swap the sides")
    func flip() throws {
        let source = LibraryFixtures.quadrants()
        let horizontal = try #require(ImageStudioImageOps.apply(.flip(horizontal: true), to: source))
        #expect(LibraryFixtures.size(horizontal) == CGSize(width: 64, height: 40))
        #expect(LibraryFixtures.name(horizontal, x: 2, y: 2) == "green")
        let vertical = try #require(ImageStudioImageOps.apply(.flip(horizontal: false), to: source))
        #expect(LibraryFixtures.name(vertical, x: 2, y: 2) == "yellow")
    }

    @Test("Crop uses the top-left space of the canvas; resize gives the asked pixels")
    func cropAndResize() throws {
        let source = LibraryFixtures.quadrants()
        let top = try #require(ImageStudioImageOps.apply(.crop(CGRect(x: 0, y: 0, width: 1, height: 0.5)), to: source))
        #expect(LibraryFixtures.size(top) == CGSize(width: 64, height: 20))
        #expect(LibraryFixtures.name(top, x: 2, y: 2) == "red")
        #expect(LibraryFixtures.name(top, x: 60, y: 18) == "green")
        let quarter = try #require(ImageStudioImageOps.apply(.crop(CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)), to: source))
        #expect(LibraryFixtures.size(quarter) == CGSize(width: 32, height: 20))
        #expect(LibraryFixtures.name(quarter, x: 10, y: 10) == "blue")
        let resized = try #require(ImageStudioImageOps.apply(.resize(CGSize(width: 128, height: 80)), to: source))
        #expect(LibraryFixtures.size(resized) == CGSize(width: 128, height: 80))
        #expect(ImageStudioImageOps.apply(.duplicate, to: source) == source, "a copy keeps the same bytes")
    }

    @Test("Aspect presets give the largest centered crop; corners keep the aspect and stay inside")
    func cropGeometry() {
        let image = CGSize(width: 1600, height: 1000)
        let square = ImageStudioImageOps.centeredCrop(ratio: 1, imageSize: image)
        #expect(abs(square.width * image.width - square.height * image.height) < 1)
        #expect(abs(square.midX - 0.5) < 0.001 && square.height == 1)
        let wide = ImageStudioImageOps.centeredCrop(ratio: 16.0 / 9, imageSize: image)
        #expect(wide.width == 1 && abs(wide.height * 1000 - 900) < 1)
        #expect(ImageStudioImageOps.centeredCrop(ratio: nil, imageSize: image) == CGRect(x: 0, y: 0, width: 1, height: 1))

        let dragged = ImageStudioImageOps.dragCorner(2, of: square, to: CGPoint(x: 2, y: 2), ratio: 1, imageSize: image)
        #expect(dragged.maxX <= 1.0001 && dragged.maxY <= 1.0001 && dragged.minX >= 0 && dragged.minY >= 0)
        #expect(abs(dragged.width * image.width - dragged.height * image.height) < 2)
        let free = ImageStudioImageOps.dragCorner(0, of: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6), to: CGPoint(x: 0.5, y: 0.1),
                                                  ratio: nil, imageSize: image)
        #expect(abs(free.minX - 0.5) < 0.001 && abs(free.minY - 0.1) < 0.001 && abs(free.maxX - 0.8) < 0.001)
        #expect(ImageStudioImageOps.clampCrop(CGRect(x: -1, y: 0.9, width: 0, height: 4)) == CGRect(x: 0, y: 0, width: 0.02, height: 1))
    }

    @Test("A local edit becomes a new written version with its parent, and the crop closes")
    func editsBecomeVersions() async throws {
        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        let library = ctx.library()
        let state = ctx.state(library)
        state.load(imageData: LibraryFixtures.quadrants(), sourceLabel: "Captura")
        let original = try #require(state.original)
        let turned = try #require(await state.applyLocalEdit(.rotate(clockwise: true)))
        #expect(turned.label == "v1" && turned.parentVersionID == original.id)
        #expect(LibraryFixtures.size(turned.imageData) == CGSize(width: 40, height: 64))
        #expect(!state.isComparingBeforeAfter)
        state.beginCrop()
        state.setCropAspect(.square)
        let rect = try #require(state.cropRect)
        let cropped = try #require(await state.applyLocalEdit(.crop(rect)))
        #expect(state.cropRect == nil)
        #expect(LibraryFixtures.size(cropped.imageData) == CGSize(width: 40, height: 40))
        #expect(state.versions.map(\.label) == ["Original", "v1", "v2"])
        let item = try #require(library.item(cropped.id))
        #expect(item.prompt == "Recortar" && item.model == "Estúdio" && item.parentID == turned.id && item.lineageID == original.id)
        #expect(library.item(original.id) != nil, "the capture is written with its first edit")
    }
}

// MARK: - Sidebar, search, selection, layout

@Suite("Image Studio · Sidebar and search")
@MainActor
struct ImageStudioSidebarLogicTests {
    @Test("Sidebar width clamps to 212...440, leaves the canvas room, and persists with the collapsed state")
    func sidebarWidth() {
        #expect(ImageStudioSidebarMetrics.clamp(100) == 212)
        #expect(ImageStudioSidebarMetrics.clamp(1000) == 440)
        #expect(ImageStudioSidebarMetrics.clamp(.nan) == 272)
        #expect(ImageStudioSidebarMetrics.clamp(272, available: 1070) == 272)
        #expect(ImageStudioSidebarMetrics.clamp(400, available: 1070) == 309)
        #expect(ImageStudioSidebarMetrics.clamp(272, available: 900) == 258)
        #expect(ImageStudioSidebarMetrics.clamp(400, available: 1400) == 400)
        #expect(ImageStudioSidebarMetrics.clamp(400, available: 500) == 212)

        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        let state = ctx.state(ctx.library())
        #expect(state.sidebarWidth == ImageStudioSidebarMetrics.defaultWidth)
        #expect(!state.isSidebarCollapsed)
        state.sidebarWidth = 999
        state.isSidebarCollapsed = true
        #expect(state.sidebarWidth == 440)
        #expect(ctx.defaults.double(forKey: "minibox.prism.studioSidebarWidth") == 440)
        let again = ctx.state(ctx.library())
        #expect(again.sidebarWidth == 440)
        #expect(again.isSidebarCollapsed)
    }

    private func item(_ prompt: String?, name: String? = nil, favorite: Bool = false, saved: Bool = false, daysAgo: Double = 0,
                      now: Date) -> ImageStudioLibraryItem {
        ImageStudioLibraryItem(fileName: UUID().uuidString + ".png", name: name, label: "v1", prompt: prompt, model: "Gemini 3 Pro",
                               createdAt: now.addingTimeInterval(-daysAgo * 86_400), favorite: favorite, savedAt: saved ? now : nil,
                               origin: .generated, pixelWidth: 10, pixelHeight: 10)
    }

    @Test("Search matches every word without accents or case; filters keep favorites or saved")
    func searchAndFilter() {
        let now = Date(timeIntervalSince1970: 1_797_250_000)
        let items = [item("Rua ao anoitecer com chuva", favorite: true, now: now), item("Montanha nevada", saved: true, now: now),
                     item(nil, name: "Logo Patcho", now: now), item("Praia ao amanhecer", favorite: true, saved: true, now: now)]
        #expect(ImageStudioLibrary.filter(items, query: "", filter: .all).count == 4)
        #expect(ImageStudioLibrary.filter(items, query: "ANOITECER", filter: .all).map(\.title) == ["Rua ao anoitecer com chuva"])
        #expect(ImageStudioLibrary.filter(items, query: "rua chuva", filter: .all).count == 1)
        #expect(ImageStudioLibrary.filter(items, query: "montanha nevada", filter: .all).count == 1)
        #expect(ImageStudioLibrary.filter(items, query: "MONTANHA névada", filter: .all).count == 1)
        #expect(ImageStudioLibrary.filter(items, query: "patcho", filter: .all).count == 1)
        #expect(ImageStudioLibrary.filter(items, query: "gemini", filter: .all).count == 4)
        #expect(ImageStudioLibrary.filter(items, query: "rua montanha", filter: .all).isEmpty)
        #expect(ImageStudioLibrary.filter(items, query: "", filter: .favorites).count == 2)
        #expect(ImageStudioLibrary.filter(items, query: "", filter: .saved).count == 2)
        #expect(ImageStudioLibrary.filter(items, query: "praia", filter: .saved).count == 1)
    }

    @Test("Days group newest first: Hoje, Ontem, then a short date")
    func sections() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        let now = Date(timeIntervalSince1970: 1_797_250_000)
        let items = (0..<60).map { index in item("Foto \(index)", daysAgo: Double(index / 20) + 0.001 * Double(index), now: now) }
        let sections = ImageStudioLibrary.sections(items, now: now, calendar: calendar)
        #expect(sections.count == 3)
        let total: Int = sections.reduce(0) { (sum: Int, section) -> Int in sum + section.items.count }
        #expect(total == 60)
        #expect(sections[0].title == "Hoje")
        #expect(sections[1].title == "Ontem")
        #expect(!sections[2].title.isEmpty && sections[2].title != "Hoje" && sections[2].title != "Ontem")
        #expect(sections.allSatisfy { section in zip(section.items, section.items.dropFirst()).allSatisfy { $0.createdAt >= $1.createdAt } })
    }

    @Test("Click opens one, ⌘ adds or removes, ⇧ selects the range")
    func selection() {
        let ids = (0..<6).map { _ in UUID() }
        var selection = ImageStudioLibrarySelection()
        let opens = selection.click(ids[1], modifier: .none, ordered: ids)
        #expect(opens)
        #expect(selection.ids == [ids[1]])
        let adds = selection.click(ids[3], modifier: .command, ordered: ids)
        #expect(!adds)
        #expect(selection.ids == [ids[1], ids[3]])
        #expect(selection.isMultiple)
        selection.click(ids[3], modifier: .command, ordered: ids)
        #expect(selection.ids == [ids[1]])
        selection.click(ids[1], modifier: .none, ordered: ids)
        selection.click(ids[4], modifier: .shift, ordered: ids)
        #expect(selection.ids == Set(ids[1...4]))
        selection.click(ids[0], modifier: .none, ordered: ids)
        #expect(selection.ids == [ids[0]] && !selection.isMultiple)
    }

    @Test("Below 900 pt the library is a slim strip; the canvas keeps 70% or more; the user's own choice and width are never rewritten")
    func sidebarModes() {
        typealias M = ImageStudioSidebarMetrics
        #expect(M.mode(available: 760, collapsed: false) == .slim)
        #expect(M.mode(available: 899, collapsed: false) == .slim)
        #expect(M.mode(available: 900, collapsed: false) == .full)
        #expect(M.mode(available: 1400, collapsed: false) == .full)
        #expect(M.mode(available: 1400, collapsed: true) == .hidden, "collapsed stays collapsed in a wide window")
        #expect(M.mode(available: 760, collapsed: true) == .hidden, "collapsed stays collapsed in a narrow window")
        #expect(M.mode(available: 1400, collapsed: false, drawerOpen: true) == .hidden)
        #expect(M.mode(available: 1400, collapsed: false, hasLibrary: false) == .hidden)

        // Full library, widest the user can drag it: the canvas keeps 70% at every window width from 900 pt up.
        for available in stride(from: CGFloat(900), through: 2600, by: 17) {
            let column = M.clamp(M.maxWidth, available: available) + M.inset
            #expect(available - column >= available * M.canvasShare, "\(available): column \(column)")
        }
        // Slim strip at 760 pt: the canvas keeps 90%.
        #expect(760 - (M.slimWidth + M.inset) >= 760 * 0.9)

        // Narrow windows only read the saved width and choice: back in a wide window both are as the user left them.
        let ctx = LibraryContext()
        defer { ctx.tearDown() }
        let state = ctx.state(ctx.library())
        state.sidebarWidth = 400
        for available in [CGFloat(700), 760, 899] {
            #expect(M.mode(available: available, collapsed: state.isSidebarCollapsed) == .slim)
            _ = M.clamp(state.sidebarWidth, available: available)
        }
        #expect(state.sidebarWidth == 400 && !state.isSidebarCollapsed)
        #expect(ctx.defaults.double(forKey: "minibox.prism.studioSidebarWidth") == 400)
        #expect(M.clamp(state.sidebarWidth, available: 1400) == 400)
    }

    @Test("Canvas layout: nothing overlaps at 1070×910, 1400×900 and 760×700, and the picture keeps its shape")
    func canvasLayout() {
        for window in [CGSize(width: 1070, height: 910), CGSize(width: 1400, height: 900), CGSize(width: 760, height: 700)] {
            let available = window.width
            let column: CGFloat = switch ImageStudioSidebarMetrics.mode(available: available, collapsed: false) {
            case .full: ImageStudioSidebarMetrics.clamp(ImageStudioSidebarMetrics.defaultWidth, available: available) + ImageStudioSidebarMetrics.inset
            case .slim: ImageStudioSidebarMetrics.slimWidth + ImageStudioSidebarMetrics.inset
            case .hidden: 0
            }
            let canvas = CGSize(width: window.width - column, height: window.height - 44)
            for aspect in [1.6, 0.75, 1.0] {
                let layout = ImageStudioCanvasLayout.make(canvas: canvas, imageAspect: aspect, showsRail: true, showsStrip: true)
                let rail = layout.rail!, strip = layout.strip!
                for (a, b) in [(layout.hero, rail), (layout.hero, strip), (layout.hero, layout.composer), (layout.hero, layout.header),
                               (strip, layout.composer), (rail, layout.composer), (layout.header, rail), (strip, rail)] {
                    #expect(!a.insetBy(dx: 0.5, dy: 0.5).intersects(b), "\(window) \(aspect): \(a) × \(b)")
                }
                #expect(layout.heroArea.contains(layout.hero.insetBy(dx: 0.5, dy: 0.5)))
                #expect(abs(layout.hero.width / layout.hero.height - aspect) < 0.02)
                #expect(layout.hero.width >= 200 && layout.hero.height >= 150, "\(window) \(aspect) hero \(layout.hero)")
                #expect(CGRect(origin: .zero, size: canvas).contains(layout.composer))
            }
        }
        #expect(ImageStudioCanvasLayout.composerMode(1200) == .wide)
        #expect(ImageStudioCanvasLayout.composerMode(700) == .medium)
        #expect(ImageStudioCanvasLayout.composerMode(440) == .compact)
    }

    @Test("Dusk text passes R18: 4.5:1 on every panel and the sky, 5.3:1 on the pearl button")
    func duskContrast() {
        for text in [StudioDusk.inkSRGB, StudioDusk.mutedSRGB, StudioDusk.faintSRGB] {
            for surface in [StudioDusk.panelTopSRGB, StudioDusk.panelSRGB, StudioDusk.insetSRGB, StudioDusk.skyTopSRGB, StudioDusk.skyMidSRGB,
                            StudioDusk.skyLowSRGB] {
                #expect(MiniBoxTheme.wcagContrastRatio(text, surface) >= 4.5, "\(text) on \(surface)")
            }
        }
        #expect(MiniBoxTheme.wcagContrastRatio(StudioDusk.pearlInkSRGB, StudioDusk.pearlSRGB) >= 5.3)
        #expect(MiniBoxTheme.wcagContrastRatio(StudioDusk.accentSRGB, StudioDusk.panelSRGB) >= 4.5)
        #expect(MiniBoxTheme.wcagContrastRatio(StudioDusk.pearlInkSRGB, StudioDusk.accentSRGB) >= 5.3)
    }

    @Test("Sky and glass sit on the Radar's slate-blue hue, within 12° of its glass tint and cards")
    func duskMatchesRadar() {
        func hue(_ c: MiniBoxTheme.SRGB) -> Double {
            Double(NSColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: 1).hueComponent) * 360
        }
        let radar = hue(MiniBoxTheme.GlassShell.tintSRGB)
        #expect(abs(radar - hue(MiniBoxTheme.GlassShell.cardSRGB)) < 12)
        for surface in [StudioDusk.skyTopSRGB, StudioDusk.skyMidSRGB, StudioDusk.skyLowSRGB, StudioDusk.ridgeSRGB,
                        StudioDusk.panelTopSRGB, StudioDusk.panelSRGB, StudioDusk.insetSRGB] {
            #expect(abs(hue(surface) - radar) < 12, "\(surface): hue \(hue(surface)) vs Radar \(radar)")
            #expect(surface.b > surface.g && surface.g > surface.r, "\(surface) is blue, never plum")
        }
    }
}
