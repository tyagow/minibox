import AppKit
import CoreGraphics
import ImageIO
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool

/// Draws the real main window on the Estúdio, with invented pictures, in every state the owner sees:
/// `MINIBOX_STUDIO_PREVIEW_DIR=/tmp/x ./scripts/test.sh --filter ImageStudioPreview`.
/// Each render is also written beside its target mock in `<dir>/comparisons/`.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_STUDIO_PREVIEW_DIR"] != nil))
struct ImageStudioPreviewTests {
    private final class StudioApp: MiniApp {
        let id = "prism", name = "Prism", tagline = "Estúdio", symbolName = "sparkles", accentColor = Color.purple
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { AnyView(Color.clear) }
    }

    /// A dusk landscape: sky, sun, three ridges and a lake. Each seed changes the light, never a real photo.
    static func scene(width: Int, height: Int, seed: Int) -> Data {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = CGFloat(width), h = CGFloat(height)
        let hue = CGFloat((seed * 37) % 100) / 100
        func color(_ hueShift: CGFloat, _ s: CGFloat, _ b: CGFloat) -> CGColor {
            NSColor(hue: (hue + hueShift).truncatingRemainder(dividingBy: 1), saturation: s, brightness: b, alpha: 1).cgColor
        }
        let sky = CGGradient(colorsSpace: space, colors: [color(0.62, 0.55, 0.28), color(0.02, 0.55, 0.92)] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(sky, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: h * 0.38), options: [.drawsAfterEndLocation])
        let sun = CGGradient(colorsSpace: space, colors: [color(0.08, 0.35, 1), color(0.08, 0.6, 1).copy(alpha: 0)!] as CFArray, locations: [0, 1])!
        let sunCenter = CGPoint(x: w * (0.3 + 0.4 * CGFloat(seed % 5) / 4), y: h * 0.5)
        context.drawRadialGradient(sun, startCenter: sunCenter, startRadius: 0, endCenter: sunCenter, endRadius: w * 0.22, options: [])
        for (index, depth) in [0.62, 0.48, 0.36].enumerated() {
            let path = CGMutablePath()
            path.move(to: .zero)
            var x: CGFloat = 0
            while x <= w {
                let y = h * (depth * 0.82 + 0.06 * sin(x / w * .pi * CGFloat(2 + index) + CGFloat(seed)) + 0.03 * sin(x / w * 17 + CGFloat(index)))
                path.addLine(to: CGPoint(x: x, y: y))
                x += w / 60
            }
            path.addLine(to: CGPoint(x: w, y: h * depth * 0.82))
            path.addLine(to: CGPoint(x: w, y: 0))
            path.closeSubpath()
            context.addPath(path)
            context.setFillColor(color(0.66, 0.45, 0.38 - CGFloat(index) * 0.11))
            context.fillPath()
        }
        let lake = CGGradient(colorsSpace: space, colors: [color(0.02, 0.4, 0.55), color(0.64, 0.5, 0.12)] as CFArray, locations: [0, 1])!
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: w, height: h * 0.2))
        context.drawLinearGradient(lake, start: CGPoint(x: 0, y: h * 0.2), end: .zero, options: [])
        context.restoreGState()
        return ChatImageStudioState.pngData(from: context.makeImage()!)!
    }

    struct Setup {
        let state: ChatImageStudioState
        let library: ImageStudioLibrary
        let root: URL
    }

    static let now = Date(timeIntervalSince1970: 1_797_260_400) // a fixed Monday afternoon

    static func setup(_ defaults: UserDefaults, store: MiniBoxImageProviderStore) -> Setup {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("minibox.preview.estudio.\(UUID().uuidString)", isDirectory: true)
        let library = ImageStudioLibrary(root: root) { url in try FileManager.default.removeItem(at: url); return nil }
        library.reloadNow()
        return Setup(state: ChatImageStudioState(store: store, defaults: defaults, library: library), library: library, root: root)
    }

    /// Sixty pictures over three days, a few favorites and saved ones.
    static func fill(_ library: ImageStudioLibrary, count: Int) throws {
        let prompts = ["Rua ao anoitecer", "Lago com névoa", "Serra ao amanhecer", "Praia dourada", "Trilha na mata", "Cidade em neon",
                       "Pista de dirt jump", "Campo de lavanda", "Ponte na chuva", "Deserto rosado"]
        for index in 0..<count {
            let day = Double(index * 3 / count)
            let created = now.addingTimeInterval(-day * 86_400 - Double(index) * 600)
            _ = try library.add(imageData: scene(width: 480, height: 300 + (index % 3) * 60, seed: index), label: "Original",
                                prompt: prompts[index % prompts.count], model: index % 2 == 0 ? "Gemini 3 Pro" : "GPT Image 1.5",
                                origin: .generated, createdAt: created, favorite: index % 7 == 0)
            if index % 5 == 0, let id = library.items.first?.id { library.markSaved(id, at: created) }
        }
    }

    /// The picture that is open: an original and three versions, so the strip shows the family.
    @discardableResult
    static func openFamily(_ state: ChatImageStudioState) throws -> ImageStudioVersion {
        state.load(imageData: scene(width: 1600, height: 1000, seed: 3), sourceLabel: "Rua ao anoitecer")
        let gemini = try #require(MiniBoxImageModel.model(id: "gemini-3-pro-image-preview"))
        let original = try #require(state.original)
        let v1 = state.appendVersion(imageData: scene(width: 1600, height: 1000, seed: 11), prompt: "Céu mais quente", model: gemini, parentID: original.id)
        let v2 = state.appendVersion(imageData: scene(width: 1600, height: 1000, seed: 21), prompt: "Lago com reflexo", model: gemini, parentID: v1.id)
        let v3 = state.appendVersion(imageData: scene(width: 1600, height: 1000, seed: 33), prompt: "Luz dourada, 85mm", model: gemini, parentID: v2.id)
        state.select(v3.id)
        state.renameSelected("Rua ao anoitecer")
        state.toggleFavorite()
        return v3
    }

    static func render(_ view: some View, _ size: NSSize) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<8 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(70))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        window.close()
        return rep
    }

    /// The render on the left, the mock on the right, both at the same height.
    static func sideBySide(_ render: CGImage, _ mock: CGImage, to url: URL) throws {
        let height = 1000
        let renderWidth = Int(Double(render.width) * Double(height) / Double(render.height))
        let mockWidth = Int(Double(mock.width) * Double(height) / Double(mock.height))
        let gap = 32
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try #require(CGContext(data: nil, width: renderWidth + mockWidth + gap * 3, height: height + gap * 2, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.05, green: 0.06, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.interpolationQuality = .high
        context.draw(render, in: CGRect(x: gap, y: gap, width: renderWidth, height: height))
        context.draw(mock, in: CGRect(x: gap * 2 + renderWidth, y: gap, width: mockWidth, height: height))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    static func mock(_ name: String) throws -> CGImage {
        let docs = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/mocks/2026-12-14-estudio/\(name)")
        let source = try #require(CGImageSourceCreateWithURL(docs as CFURL, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    enum Scenario: String, CaseIterable {
        case vazia, umaImagem = "uma-imagem", sessenta, versoes, comparar, recorte, gerando, erro, recolhida, selecao
        /// The full library floating over the canvas, opened from the slim strip (only below 900 pt).
        case biblioteca = "biblioteca-aberta"
        var mockName: String { self == .recorte || self == .selecao ? "B-estudio-recorte.png" : "A-estudio-biblioteca.png" }
    }

    @Test func studioStates() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_STUDIO_PREVIEW_DIR"]), isDirectory: true)
        let comparisons = folder.appendingPathComponent("comparisons", isDirectory: true)
        try FileManager.default.createDirectory(at: comparisons, withIntermediateDirectories: true)
        let suite = "minibox.test.estudio.preview.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MiniBoxImageProviderStore(defaults: defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(),
                                              environmentProvider: { ["GEMINI_API_KEY": "k"] })
        store.selectedModelID = "gemini-3-pro-image-preview"
        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        registry.register(StudioApp())
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
        navigation.open(.studio)

        var roots: [URL] = []
        defer { for root in roots { try? FileManager.default.removeItem(at: root) } }
        let sizes = [NSSize(width: 1070, height: 910), NSSize(width: 1400, height: 900), NSSize(width: 760, height: 700)]
        for scenario in Scenario.allCases {
            for size in sizes where scenario != .biblioteca || size.width < ImageStudioSidebarMetrics.slimBelow {
                defaults.removeObject(forKey: "minibox.prism.studioSidebarCollapsed")
                let setup = Self.setup(defaults, store: store)
                roots.append(setup.root)
                let state = setup.state
                switch scenario {
                case .vazia:
                    break
                case .umaImagem:
                    _ = state.importImageData(Self.scene(width: 1600, height: 1000, seed: 5), name: "Serra ao amanhecer")
                case .sessenta:
                    try Self.fill(setup.library, count: 60)
                    if let item = setup.library.items.dropFirst(4).first { state.open(item) }
                case .biblioteca:
                    try Self.fill(setup.library, count: 24)
                    try Self.openFamily(state)
                    state.isLibraryPeeking = true
                case .versoes, .comparar, .recolhida, .gerando, .erro:
                    try Self.fill(setup.library, count: 24)
                    try Self.openFamily(state)
                    if scenario == .comparar { state.isComparingBeforeAfter = true; state.splitPosition = 0.46 }
                    if scenario == .recolhida { state.isSidebarCollapsed = true }
                    if scenario == .gerando {
                        state.prompt = "Trocar o céu por um pôr do sol com nuvens rosadas"
                        state.isGenerating = true
                        state.progressMessage = "Gemini 3 Pro está criando…"
                    }
                    if scenario == .erro {
                        state.prompt = "Trocar o céu"
                        state.lastError = "O Gemini recusou a chave. Confira a conta em Ajustes."
                    }
                case .recorte:
                    try Self.fill(setup.library, count: 24)
                    try Self.openFamily(state)
                    state.beginCrop()
                    state.setCropAspect(.sixteenNine)
                case .selecao:
                    try Self.fill(setup.library, count: 24)
                    try Self.openFamily(state)
                    let ids = setup.library.items.prefix(6).map(\.id)
                    state.librarySelection.click(ids[1], modifier: .none, ordered: ids)
                    state.librarySelection.click(ids[2], modifier: .command, ordered: ids)
                    state.librarySelection.click(ids[4], modifier: .command, ordered: ids)
                }
                await state.waitForOpen()
                await setup.library.waitForThumbnails()
                let placeView: @MainActor (MainPlace, MiniApp) -> AnyView? = { place, _ in
                    place == .studio ? AnyView(ChatImageStudioView(state: state, session: nil, now: Self.now)) : nil
                }
                let view = MainWindowView(navigation: navigation, updater: .shared, onSearch: {}, placeView: placeView) { Color.clear }
                    .environment(\.mainGlassNativeBlur, false)
                    .overlay(alignment: .topLeading) {
                        // The window buttons, which a borderless test window does not draw.
                        HStack(spacing: 8) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 12) } }
                            .frame(height: 12).padding(.leading, 14).padding(.top, 16)
                    }
                let rep = try await Self.render(view, size)
                let name = "estudio-\(scenario.rawValue)-\(Int(size.width))x\(Int(size.height))"
                let png = try #require(rep.representation(using: .png, properties: [:]))
                try png.write(to: folder.appendingPathComponent(name + ".png"))
                let image = try #require(rep.cgImage)
                try Self.sideBySide(image, try Self.mock(scenario.mockName), to: comparisons.appendingPathComponent(name + "-vs-mock.png"))
            }
        }
    }
}
