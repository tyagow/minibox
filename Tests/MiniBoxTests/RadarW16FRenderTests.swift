import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// Pictures for W16F (large visual viewer, safe choices), drawn at 2× with invented cards and drawn placeholder images:
/// `W16F_DIR=/tmp/w16f W16F_STAGE=after ./scripts/test.sh --filter RadarW16FRender`.
/// Nothing here reads the screen, the real Radar board, the app's data or any real image.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["W16F_DIR"] != nil))
struct RadarW16FRenderTests {
    static var folder: URL {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["W16F_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
        return root.appendingPathComponent(ProcessInfo.processInfo.environment["W16F_STAGE"] ?? "after", isDirectory: true)
    }

    /// An invented poster: sky, hills, a drawn cyclist on a bike, and the option's letter.
    static func poster(_ letter: String, hue: CGFloat) -> String {
        let w = 1600, h = 1080
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let sky = NSGradient(starting: NSColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1),
                             ending: NSColor(hue: hue, saturation: 0.75, brightness: 0.45, alpha: 1))!
        sky.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: -90)
        NSColor(hue: (hue + 0.3).truncatingRemainder(dividingBy: 1), saturation: 0.5, brightness: 0.35, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: -300, y: -500, width: 1300, height: 820)).fill()
        NSColor(hue: (hue + 0.35).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.25, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 600, y: -560, width: 1400, height: 860)).fill()
        // The bike: two wheels, a frame, a rider.
        NSColor(white: 0.08, alpha: 1).setStroke()
        let wheelA = NSRect(x: 520, y: 220, width: 230, height: 230), wheelB = NSRect(x: 880, y: 220, width: 230, height: 230)
        for wheel in [wheelA, wheelB] { let p = NSBezierPath(ovalIn: wheel); p.lineWidth = 18; p.stroke() }
        let frame = NSBezierPath()
        frame.move(to: NSPoint(x: 635, y: 335)); frame.line(to: NSPoint(x: 800, y: 335)); frame.line(to: NSPoint(x: 995, y: 335))
        frame.move(to: NSPoint(x: 635, y: 335)); frame.line(to: NSPoint(x: 740, y: 500)); frame.line(to: NSPoint(x: 800, y: 335))
        frame.move(to: NSPoint(x: 740, y: 500)); frame.line(to: NSPoint(x: 940, y: 500)); frame.line(to: NSPoint(x: 995, y: 335))
        frame.move(to: NSPoint(x: 940, y: 500)); frame.line(to: NSPoint(x: 960, y: 560))
        frame.lineWidth = 16; frame.lineCapStyle = .round; frame.stroke()
        let rider = NSBezierPath()
        rider.move(to: NSPoint(x: 760, y: 520)); rider.line(to: NSPoint(x: 840, y: 700)); rider.line(to: NSPoint(x: 955, y: 575))
        rider.move(to: NSPoint(x: 760, y: 520)); rider.line(to: NSPoint(x: 830, y: 420)); rider.line(to: NSPoint(x: 800, y: 335))
        rider.lineWidth = 26; rider.lineCapStyle = .round
        NSColor(hue: (hue + 0.5).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.9, alpha: 1).setStroke()
        rider.stroke()
        NSColor(white: 0.95, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 815, y: 700, width: 80, height: 80)).fill()
        // Fine print that only zoom can read.
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.white]
        ("Linha inventada \(letter) · teste de zoom · 14 px" as NSString).draw(at: NSPoint(x: 1180, y: 60), withAttributes: small)
        let big: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 260, weight: .heavy), .foregroundColor: NSColor.white]
        (letter as NSString).draw(at: NSPoint(x: 90, y: 700), withAttributes: big)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!.base64EncodedString()
    }

    static func studioMock() -> TickerParsedVisualMock {
        let variants = [("a", "Clássica", 0.58), ("b", "Receita", 0.08), ("c", "Noturna", 0.72)].map { id, name, hue in
            let data = poster(id.uppercased(), hue: hue)
            return TickerParsedVisualMockVariant(id: id, label: name, notes: "Cartaz inventado \(id.uppercased()) para o teste",
                                                 payload: .imageBase64(dataBase64: data, format: .png, byteCount: (data.count * 3) / 4))
        }
        return TickerParsedVisualMock(mockID: "invented-poster", title: "Cartaz inventado", viewport: .init(width: 800, height: 540),
                                      allowPins: true, variants: variants)
    }

    static let actions: [TickerCardAction] = [
        .init(id: "pick_a", label: "A · Linha Clássica", style: .primary),
        .init(id: "pick_b", label: "B · Linha de Receita"),
        .init(id: "pick_c", label: "C · Linha Noturna"),
    ]

    /// Draws at 2× into its own bitmap.
    static func draw(_ view: some View, _ size: NSSize) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<10 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(90))
        }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        window.close()
        return rep
    }

    static func shoot(_ view: some View, size: NSSize, name: String) async throws {
        let scene = ZStack {
            LinearGradient(colors: [Color(red: 0.13, green: 0.20, blue: 0.36), Color(red: 0.55, green: 0.42, blue: 0.48)],
                           startPoint: .top, endPoint: .bottom)
            view.frame(width: size.width, height: size.height)
        }
        .environment(\.miniboxAppearanceLevel, MiniBoxTransparency.glass.level)
        .environment(\.miniboxDesktopLuminance, 0.25)
        let rep = try await draw(scene, size)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
    }

    private final class Page: MiniApp {
        let id: String, name = "Exemplo", tagline = "Exemplo", symbolName = "star", accentColor = Color.blue
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        init(_ id: String) { self.id = id }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { nil }
    }

    @Test func pictures() async throws {
        let suite = "minibox.test.w16f.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let reader = TickerReader(defaults: defaults) { _, _ in
            #"{"veredito":"precisa","frase":"Três cartazes inventados para escolher um.","motivo":"inventado","falta":[],"fatos":[],"trecho":""}"#
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.isHUDVisible = false
        config.displayScale.set(readingScale: 1.0, density: .balanced, persist: false)
        let floating = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                           place: .floating, defaults: defaults, reader: reader)
        let main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)
        let item = try #require(store.post(text: "Qual cartaz inventado fica?", fullContent: "Três versões do cartaz de teste.",
                                           source: "Estúdio de teste", visual: TickerVisualPayload(visualMock: Self.studioMock()),
                                           interaction: TickerInteractionState(templateID: "visual_review", actions: Self.actions)))
        _ = await reader.waitForReading(item, seconds: 5)

        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        for id in ["ticker", "prism", "snapshot"] { registry.register(Page(id)) }
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { store.pendingActionItems.count }, problems: { 0 })
        navigation.open(.radar)
        let metrics = config.displayScale.metrics
        for host in [floating, main] { host.present(.list); host.open(item) }
        let mainWindow = MainWindowView(navigation: navigation, updater: .shared, onSearch: {}, placeView: { place, _ in
            place == .radar ? AnyView(TickerSurfaceView(controller: main, floatingRadar: floating)) : nil
        }) { EmptyView() }
            .environment(\.mainGlassNativeBlur, false)
            .environment(\.miniboxShellNativeBlur, false)
            .environment(\.miniboxScale, metrics).font(metrics.font(.body))
        let detached = TickerSurfaceView(controller: floating)
            .environment(\.miniboxShellNativeBlur, false)
            .environment(\.miniboxScale, metrics).font(metrics.font(.body))

        // (1) and (2): the opened card, tab A on screen.
        try await Self.shoot(detached, size: NSSize(width: 520, height: 700), name: "1-detached-520x700")
        try await Self.shoot(mainWindow, size: NSSize(width: 1440, height: 900), name: "2-main-1440x900")
        // (1b) the visual of the opened card at the detached Radar's reading width (425 pt), as the card draws it.
        let parsedMock = try #require(TickerReadingView.sandboxMock(from: Self.studioMock()))
        let cardVisual = MiniBoxVisualMockReviewView(mock: parsedMock, selectedVariantID: .constant("a"), pins: .constant([]))
            .frame(width: 425).fixedSize(horizontal: false, vertical: true)
            .environment(\.miniboxIsGlassShell, true)
            .environment(\.miniboxScale, metrics).font(metrics.font(.body))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.top, 20)
        try await Self.shoot(cardVisual, size: NSSize(width: 465, height: 520), name: "1b-detached-card-visual-425")
        // (5) before the click: tab B on screen in the card; which button is lit.
        let draft = store.decisions.draft(for: item)
        draft.selectedVisualVariantID = "b"
        try await Self.shoot(mainWindow, size: NSSize(width: 1440, height: 900), name: "5a-main-tab-b-before-click")
        draft.selectedVisualVariantID = "a"
        // W16F-AFTER-BEGIN
        // (3) the large viewer at fit, and at 300% with pin #1.
        var pins = [MiniBoxVisualPin(id: "p1", number: 1, variantID: "a", xPct: 52, yPct: 41, viewportX: 416, viewportY: 221,
                                     note: "[Visual] Ciclista inventado: subir o contraste do capacete")]
        let mock = try #require(TickerReadingView.sandboxMock(from: Self.studioMock()))
        let zoom = MiniBoxVisualZoomModel()
        var selected = "a"
        func viewer() -> some View {
            MiniBoxVisualMockReviewView(viewerMock: mock, selectedVariantID: Binding(get: { selected }, set: { selected = $0 }),
                                        pins: Binding(get: { pins }, set: { pins = $0 }), zoom: zoom) {}
                .environment(\.miniboxIsGlassShell, false)
                .padding(MiniBoxTheme.Space.s3)
                .miniBoxWindowShell()
                .environment(\.miniboxShellNativeBlur, false)
                .environment(\.miniboxScale, metrics).font(metrics.font(.body))
        }
        try await Self.shoot(viewer(), size: NSSize(width: 1440, height: 900), name: "3a-viewer-fit")
        zoom.set(3, anchor: CGPoint(x: zoom.container.width * 0.5, y: zoom.container.height * 0.42))
        try await Self.shoot(viewer(), size: NSSize(width: 1440, height: 900), name: "3b-viewer-300-pin")
        pins = []

        // (4) a choice during the undo window (main window and detached Radar).
        main.choiceUndo.sleep = { _ in try? await Task.sleep(for: .seconds(3600)) }
        floating.choiceUndo.sleep = main.choiceUndo.sleep
        let pickA = try #require(item.interaction?.actions.first)
        main.scheduleChoice(pickA, for: item, draft: draft, confirmed: false)
        try await Self.shoot(mainWindow, size: NSSize(width: 1440, height: 900), name: "4-main-undo-window")
        main.choiceUndo.cancel(item.id)

        // (5) the mismatch: tab A on screen, click "B · Linha de Receita".
        let pickB = try #require(item.interaction?.actions.first { $0.id == "pick_b" })
        main.scheduleChoice(pickB, for: item, draft: draft, confirmed: false)
        try await Self.shoot(mainWindow, size: NSSize(width: 1440, height: 900), name: "5b-main-mismatch-undo")
        floating.choiceUndo.cancel(item.id)
        main.choiceUndo.cancel(item.id)
        floating.scheduleChoice(pickB, for: item, draft: draft, confirmed: false)
        try await Self.shoot(detached, size: NSSize(width: 520, height: 700), name: "5c-detached-mismatch-undo")
        floating.choiceUndo.cancel(item.id)
        // W16F-AFTER-END
        // W16F-BEFORE-BEGIN
        // The same click before W16F: the response leaves at once with action pick_b and option a.
        // let result = store.decisions.commit(draft, actionID: "pick_b", explicitClick: true, store: store)
        // W16F-BEFORE-END
    }
}
