import AppKit
import CoreGraphics
import Foundation
import ImageIO
import MiniBoxCore
@testable import SnapShotTool
import SwiftUI
import Testing

@Suite("MiniBox Core & SnapShot Tests")
struct MiniBoxTests {

    @Test("AnnotationHistory supports commit, undo, redo, and step numbering")
    func annotationHistoryUndoRedo() {
        var history = AnnotationHistory()
        #expect(!history.canUndo)
        #expect(!history.canRedo)
        #expect(history.nextStepNumber == 1)

        let badge1 = Annotation(
            kind: .stepBadge(center: CGPoint(x: 40, y: 40), number: history.nextStepNumber, radius: 14),
            color: .crimson,
            strokeWidth: 4
        )
        history.commit { $0.append(badge1) }
        #expect(history.items.count == 1)
        #expect(history.canUndo)
        #expect(history.nextStepNumber == 2)

        let arrow = Annotation(
            kind: .arrow(start: CGPoint(x: 10, y: 10), end: CGPoint(x: 100, y: 80)),
            color: .blue,
            strokeWidth: 4
        )
        history.commit { $0.append(arrow) }
        #expect(history.items.count == 2)

        let didUndo = history.undo()
        #expect(didUndo)
        #expect(history.items.count == 1)
        #expect(history.canRedo)

        let didRedo = history.redo()
        #expect(didRedo)
        #expect(history.items.count == 2)
        #expect(!history.canRedo)
    }

    @Test("Annotation hit testing and translation work accurately")
    func annotationHitTestAndTranslate() {
        let arrow = Annotation(
            kind: .arrow(start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 0)),
            color: .crimson,
            strokeWidth: 4
        )
        #expect(arrow.hitTest(point: CGPoint(x: 50, y: 2)))
        #expect(!arrow.hitTest(point: CGPoint(x: 50, y: 40)))

        let moved = arrow.translated(dx: 20, dy: 50)
        #expect(moved.hitTest(point: CGPoint(x: 70, y: 50)))
        #expect(!moved.hitTest(point: CGPoint(x: 50, y: 0)))

        let rect = Annotation(
            kind: .rectangle(rect: CGRect(x: 10, y: 10, width: 100, height: 80), filled: false),
            color: .green,
            strokeWidth: 4
        )
        #expect(rect.hitTest(point: CGPoint(x: 10, y: 50)))
        #expect(!rect.hitTest(point: CGPoint(x: 60, y: 50))) // hollow interior
    }

    @Test("AnnotationRenderer composites Retina crop with all annotation types into valid PNG")
    @MainActor
    func rendererCompositesAllAnnotationsToPNG() throws {
        // Create a synthetic 400x300 Retina (2x) image for a 200x150 logical screen
        let width = 400
        let height = 300
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.15, green: 0.25, blue: 0.45, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 100, y: 80, width: 200, height: 140))

        let source = try #require(ctx.makeImage())
        let logicalBounds = CGRect(x: 0, y: 0, width: 200, height: 150)
        let selection = CGRect(x: 20, y: 20, width: 160, height: 110)

        let annotations: [Annotation] = [
            Annotation(kind: .freehand(points: [CGPoint(x: 30, y: 30), CGPoint(x: 60, y: 50), CGPoint(x: 90, y: 40)], isHighlighter: false), color: .crimson, strokeWidth: 4),
            Annotation(kind: .freehand(points: [CGPoint(x: 30, y: 60), CGPoint(x: 120, y: 60)], isHighlighter: true), color: .yellow, strokeWidth: 4),
            Annotation(kind: .arrow(start: CGPoint(x: 30, y: 90), end: CGPoint(x: 140, y: 90)), color: .orange, strokeWidth: 4),
            Annotation(kind: .rectangle(rect: CGRect(x: 40, y: 40, width: 50, height: 35), filled: false), color: .green, strokeWidth: 3),
            Annotation(kind: .ellipse(rect: CGRect(x: 100, y: 30, width: 40, height: 40), filled: true), color: .blue, strokeWidth: 3),
            Annotation(kind: .pixelate(rect: CGRect(x: 50, y: 70, width: 60, height: 30), blockSize: 8), color: .black, strokeWidth: 4),
            Annotation(kind: .stepBadge(center: CGPoint(x: 150, y: 50), number: 1, radius: 14), color: .purple, strokeWidth: 4),
            Annotation(kind: .text(origin: CGPoint(x: 35, y: 100), text: "Fix here", fontSize: 16), color: .white, strokeWidth: 4)
        ]

        let composited = try #require(AnnotationRenderer.renderComposite(
            sourceImage: source,
            logicalBounds: logicalBounds,
            selectionRect: selection,
            annotations: annotations
        ))

        // Expect exact 2x Retina pixel dimensions (160*2 x 110*2)
        #expect(composited.width == 320)
        #expect(composited.height == 220)

        let png = try #require(AnnotationRenderer.pngData(from: composited))
        #expect(png.count > 200)
        // PNG magic header bytes: 89 50 4E 47
        #expect(Array(png.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])
    }

    @Test("MiniAppRegistry manages registration, enablement, hotkeys, and URL dispatch")
    @MainActor
    func registryLifecycleAndURLDispatch() throws {
        let suiteName = "com.tiago.minibox.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        let mock = MockMiniApp()
        registry.register(mock)

        #expect(registry.apps.count == 1)
        #expect(registry.isEnabled(mock.id))
        #expect(registry.hotkey(for: mock) == .cmdShiftX)

        // Custom hotkey override + reset
        let custom = HotkeyDescriptor(keyCode: 12, carbonModifiers: 256)
        registry.setHotkey(custom, for: mock.id)
        #expect(registry.hotkey(for: mock) == custom)

        registry.resetHotkey(for: mock.id)
        #expect(registry.hotkey(for: mock) == .cmdShiftX)

        // URL scheme dispatch (primary + secondary shortcut action)
        let url = try #require(URL(string: "minibox://run/mock"))
        #expect(registry.handleURL(url))
        #expect(mock.launchCount == 1)

        let secondaryURL = try #require(URL(string: "minibox://run/mock.secondary"))
        #expect(registry.handleURL(secondaryURL))
        #expect(mock.secondaryCount == 1)

        // System-level Hub toggle shortcut (⌘⇧M default, customizable + URL dispatch)
        var hubToggled = 0
        registry.registerSystemShortcut(
            MiniAppShortcutAction(
                id: MiniAppRegistry.openHubActionID,
                title: "Open / Toggle MiniBox Hub",
                symbolName: "square.grid.2x2.fill",
                defaultHotkey: MiniAppRegistry.defaultOpenHubHotkey
            ) {
                hubToggled += 1
            }
        )
        let hubAction = try #require(registry.systemShortcuts.first(where: { $0.id == MiniAppRegistry.openHubActionID }))
        #expect(registry.hotkey(for: hubAction)?.displayString == "⇧⌘M")
        let hubURL = try #require(URL(string: "minibox://run/minibox.open-hub"))
        #expect(registry.handleURL(hubURL))
        #expect(hubToggled == 1)

        // Secondary shortcut customization & reset
        let extra = try #require(mock.additionalShortcuts.first)
        #expect(registry.hotkey(for: extra) == .ctrlShiftG)
        registry.setHotkey(.ctrlShiftV, for: extra.id)
        #expect(registry.hotkey(for: extra) == .ctrlShiftV)
        registry.resetHotkey(for: extra.id)
        #expect(registry.hotkey(for: extra) == .ctrlShiftG)

        // Disabled app does not launch primary or secondary actions
        registry.setEnabled(false, for: mock.id)
        #expect(!registry.isEnabled(mock.id))
        registry.launch(mock.id)
        #expect(!registry.runShortcutAction(extra.id))
        #expect(mock.launchCount == 1)
        #expect(mock.secondaryCount == 1)
    }

    @Test("SelectionGeometry hits and resizes all 4 diagonal corners and edges accurately")
    func selectionGeometryDiagonalHandles() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let rect = CGRect(x: 200, y: 150, width: 300, height: 200) // maxX=500, maxY=350

        // Corner hit tests (even slightly offset from exact corner)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 205, y: 156), in: rect) == .topLeft)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 494, y: 154), in: rect) == .topRight)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 506, y: 356), in: rect) == .bottomRight)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 196, y: 346), in: rect) == .bottomLeft)

        // Resize top-left diagonally outward
        let rTL = SelectionGeometry.resizedRect(from: rect, handle: .topLeft, to: CGPoint(x: 100, y: 50), bounds: bounds)
        #expect(rTL == CGRect(x: 100, y: 50, width: 400, height: 300))

        // Resize top-right diagonally
        let rTR = SelectionGeometry.resizedRect(from: rect, handle: .topRight, to: CGPoint(x: 650, y: 100), bounds: bounds)
        #expect(rTR == CGRect(x: 200, y: 100, width: 450, height: 250))

        // Resize bottom-right diagonally
        let rBR = SelectionGeometry.resizedRect(from: rect, handle: .bottomRight, to: CGPoint(x: 600, y: 450), bounds: bounds)
        #expect(rBR == CGRect(x: 200, y: 150, width: 400, height: 300))

        // Resize bottom-left diagonally
        let rBL = SelectionGeometry.resizedRect(from: rect, handle: .bottomLeft, to: CGPoint(x: 120, y: 400), bounds: bounds)
        #expect(rBL == CGRect(x: 120, y: 150, width: 380, height: 250))

        // Edge hit test along top border away from corners
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 350, y: 151), in: rect) == .top)
    }

    @Test("SnapShotStorage auto-saves PNGs to folder, lists newest-first, and loads back")
    @MainActor
    func storageAutoSavesAndListsScreenshots() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-storage-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "com.tiago.minibox.storage.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let storage = SnapShotStorage(defaults: defaults, customFolder: tempDir)
        #expect(storage.isAutoSaveEnabled)
        #expect(storage.items.isEmpty)

        // Create two synthetic images and auto-save both
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: 120,
            height: 80,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.9, green: 0.3, blue: 0.2, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        let img = try #require(ctx.makeImage())

        let first = try #require(storage.autoSaveIfEnabled(img))
        let second = try #require(storage.autoSaveIfEnabled(img))
        #expect(first.filename != second.filename)
        #expect(storage.items.count == 2)
        #expect(first.pixelWidth == 120)
        #expect(first.pixelHeight == 80)

        let reloaded = try #require(storage.loadCGImage(for: first))
        #expect(reloaded.width == 120)
        #expect(reloaded.height == 80)
        #expect(SnapShotStorage.thumbnail(at: first.url, maxPixelSize: 480) != nil)
    }

    @Test("SnapShotStorage.filterItems handles empty queries and matches filename or dimensions case-insensitively")
    func storageFilterItemsPureHelper() throws {
        let items = [
            Self.makeScreenshot(url: URL(fileURLWithPath: "/tmp/Screenshot 2026-12-08 at 10.15.30.png"), filename: "Screenshot 2026-12-08 at 10.15.30.png", width: 1920, height: 1080),
            Self.makeScreenshot(url: URL(fileURLWithPath: "/tmp/capture_final_v2.png"), filename: "capture_final_v2.png", width: 800, height: 600)
        ]

        // Empty and whitespace-only queries return everything unchanged
        #expect(SnapShotStorage.filterItems(items, query: "").count == 2)
        #expect(SnapShotStorage.filterItems(items, query: "   \n\t ").count == 2)

        // Case-insensitive filename match
        #expect(SnapShotStorage.filterItems(items, query: "SCREENSHOT").map(\.id) == [items[0].id])
        #expect(SnapShotStorage.filterItems(items, query: "capture_final").map(\.id) == [items[1].id])

        // Dimensions label match (e.g. "1920")
        #expect(SnapShotStorage.filterItems(items, query: "1920").map(\.id) == [items[0].id])
        #expect(SnapShotStorage.filterItems(items, query: "800 × 600").map(\.id) == [items[1].id])

        // Non-matching query filters everything out
        #expect(SnapShotStorage.filterItems(items, query: "no-such-match").isEmpty)
    }

    @Test("SnapShotStorage.thumbnail decodes a synthetic PNG at inspector resolution")
    @MainActor
    func storageLoadThumbnailAtInspectorResolution() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-thumb-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Write a synthetic 2400x1600 PNG to disk
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: 2400,
            height: 1600,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 2400, height: 1600))
        let img = try #require(ctx.makeImage())

        let pngURL = tempDir.appendingPathComponent("synthetic.png")
        let dest = try #require(CGImageDestinationCreateWithURL(pngURL as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        #expect(CGImageDestinationFinalize(dest))

        let cgThumb = try #require(SnapShotStorage.thumbnail(at: pngURL, maxPixelSize: 1200))
        #expect(cgThumb.width > 0 && cgThumb.width <= 1200)
        #expect(cgThumb.height > 0 && cgThumb.height <= 1200)
    }

    private static func makeScreenshot(url: URL, filename: String, width: Int, height: Int) -> SavedScreenshot {
        SavedScreenshot(
            id: url.path,
            url: url,
            filename: filename,
            createdAt: Date(),
            pixelWidth: width,
            pixelHeight: height,
            fileSizeBytes: 0
        )
    }

    @MainActor
    @Test func sharedEntityBusDiscoveryAndDispatch() {
        let bus = MiniBoxHandoff.shared
        let actionID = "test.entity-bus.consumer"
        defer { bus.unregisterEntityAction(id: actionID) }

        var received: [MiniBoxEntity] = []
        bus.registerEntityAction(
            MiniBoxEntityAction(
                id: actionID,
                targetAppID: "test-consumer",
                title: "Consume Text",
                symbolName: "sparkles",
                acceptedKinds: [.text, .link],
                handler: { entity in
                    received.append(entity)
                }
            )
        )

        let textActions = bus.actions(for: .text, excludingAppID: "sender-app")
        #expect(textActions.contains(where: { $0.id == actionID }))

        let selfExcluded = bus.actions(for: .text, excludingAppID: "test-consumer")
        #expect(!selfExcluded.contains(where: { $0.id == actionID }))

        let imageActions = bus.actions(for: .image)
        #expect(!imageActions.contains(where: { $0.id == actionID }))

        let textEntity = MiniBoxEntity.text(
            "Ship MiniBox entity bus",
            title: "Release Note",
            details: "Decoupled cross-app entities",
            urlString: "https://example.com/release",
            sourceAppID: "sender-app",
            sourceName: "Sender"
        )
        #expect(textEntity.combinedText.contains("Release Note"))
        #expect(textEntity.combinedText.contains("Ship MiniBox entity bus"))
        #expect(textEntity.combinedText.contains("https://example.com/release"))

        #expect(bus.dispatch(entity: textEntity, toActionID: actionID))
        #expect(received.count == 1)
        #expect(received.first?.id == textEntity.id)

        let imageEntity = MiniBoxEntity.image(
            pngData: Data([0x89, 0x50, 0x4E, 0x47]),
            pixelWidth: 10,
            pixelHeight: 10,
            sourceAppID: "sender-app",
            sourceName: "Sender"
        )
        #expect(!bus.dispatch(entity: imageEntity, toActionID: actionID))
        #expect(received.count == 1)
    }

    @MainActor
    @Test func aiKeyVaultResolvesInlineThenCustomEnvThenSavedThenDefaultEnv() {
        let suiteName = "minibox.tests.aikeyvault.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let vault = MiniBoxAIKeyVault(defaults: defaults)
        #expect(vault.keySource(for: .openAI, environment: [:]) == .none)
        #expect(vault.keySource(for: .openAI, environment: ["OPENAI_API_KEY": "env-key"]) == .environment("OPENAI_API_KEY"))

        vault.setSavedKey("saved-key", for: .openAI)
        #expect(vault.keySource(for: .openAI, environment: ["OPENAI_API_KEY": "env-key"]) == .saved)

        // Precedence: inline > customEnv > saved > defaultEnv
        let inlineHit = MiniBoxAIKeyVault.resolveKey(
            for: .openAI,
            inlineKey: "inline-key",
            customEnvVar: "CUSTOM_KEY",
            defaults: defaults,
            environment: ["CUSTOM_KEY": "custom-env", "OPENAI_API_KEY": "default-env"]
        )
        #expect(inlineHit == "inline-key")

        let customEnvHit = MiniBoxAIKeyVault.resolveKey(
            for: .openAI,
            inlineKey: "",
            customEnvVar: "CUSTOM_KEY",
            defaults: defaults,
            environment: ["CUSTOM_KEY": "custom-env", "OPENAI_API_KEY": "default-env"]
        )
        #expect(customEnvHit == "custom-env")

        let savedHit = MiniBoxAIKeyVault.resolveKey(
            for: .openAI,
            defaults: defaults,
            environment: ["OPENAI_API_KEY": "default-env"]
        )
        #expect(savedHit == "saved-key")

        vault.setSavedKey("", for: .openAI)
        let geminiAltEnv = MiniBoxAIKeyVault.resolveKey(
            for: .gemini,
            defaults: defaults,
            environment: ["GOOGLE_API_KEY": "gem-google-key"]
        )
        #expect(geminiAltEnv == "gem-google-key")
    }

    @MainActor
    @Test func aiFallbackResolvesConfiguredOrAutoDiscoveredCloudProvider() {
        let suiteName = "minibox.tests.aifallback.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MiniBoxAIFallbackStore(defaults: defaults)
        store.isEnabled = true
        store.fallbackProfile = MiniBoxAIProfile(backend: .openAI, model: "gpt-4.1-mini", effort: .low)

        // When configured fallback has a key, it is selected
        let configured = MiniBoxAIFallbackStore.resolveUsableFallback(
            excluding: .splashLocal,
            defaults: defaults,
            environment: ["OPENAI_API_KEY": "sk-test"]
        )
        #expect(configured?.backend == .openAI)
        #expect(configured?.model == "gpt-4.1-mini")

        // When configured fallback has no key, auto-discovers another configured cloud provider key
        let autoDiscovered = MiniBoxAIFallbackStore.resolveUsableFallback(
            excluding: .splashLocal,
            defaults: defaults,
            environment: ["ANTHROPIC_API_KEY": "sk-ant-test"]
        )
        #expect(autoDiscovered?.backend == .anthropic)

        // When disabled and no cloud keys exist, returns nil
        store.isEnabled = false
        let none = MiniBoxAIFallbackStore.resolveUsableFallback(
            excluding: .splashLocal,
            defaults: defaults,
            environment: [:]
        )
        #expect(none == nil)
    }

    @MainActor
    @Test func commandSearchAggregatesFiltersAndSortsProviders() {
        let providerID = "test.search.\(UUID().uuidString)"
        defer { MiniBoxCommandSearch.shared.unregisterProvider(id: providerID) }

        var triggered = false
        MiniBoxCommandSearch.shared.registerProvider(id: providerID) { query in
            guard let score = MiniBoxCommandSearch.matchScore(
                query: query,
                title: "Quantum Release Plan",
                subtitle: "Prism session memory"
            ) else { return [] }
            return [
                MiniBoxSearchResult(
                    id: "\(providerID).item",
                    title: "Quantum Release Plan",
                    subtitle: "Prism session memory",
                    category: .prism,
                    symbolName: "diamond.fill",
                    score: score
                ) {
                    triggered = true
                }
            ]
        }

        let hits = MiniBoxCommandSearch.shared.search(query: "quantum", category: .prism)
        #expect(hits.contains(where: { $0.id == "\(providerID).item" }))
        hits.first(where: { $0.id == "\(providerID).item" })?.perform()
        #expect(triggered)

        let wrongCategory = MiniBoxCommandSearch.shared.search(query: "quantum", category: .ticker)
        #expect(!wrongCategory.contains(where: { $0.id == "\(providerID).item" }))
    }
}

@MainActor
private final class MockMiniApp: MiniApp {
    let id = "mock"
    let name = "Mock Tool"
    let tagline = "Test mini-app"
    let symbolName = "hammer"
    let accentColor: Color = .blue
    let category: MiniAppCategory = .developer
    let defaultHotkey: HotkeyDescriptor? = .cmdShiftX
    let menuActions: [MiniAppMenuAction] = []
    var launchCount = 0
    var secondaryCount = 0

    var additionalShortcuts: [MiniAppShortcutAction] {
        [
            MiniAppShortcutAction(
                id: "mock.secondary",
                title: "Secondary Action",
                symbolName: "bolt.fill",
                defaultHotkey: .ctrlShiftG
            ) { [weak self] in
                self?.secondaryCount += 1
            }
        ]
    }

    func triggerPrimaryAction() {
        launchCount += 1
    }
}
