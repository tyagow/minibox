import AppKit
import Observation
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// Pictures for W16I: the main window at 1440×900, drawn at 2×, after the key 3 is pressed, with the Foco lens's tooltip
/// ("Foco · um item por vez · 3") as the app draws it on hover. Invented cards only:
/// `W16I_DIR=/private/tmp/w16i W16I_STAGE=after ./scripts/test.sh --filter RadarW16IRender`.
/// Nothing here reads the screen, the real Radar board or the app's data.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["W16I_DIR"] != nil))
struct RadarW16IRenderTests {
    static var stage: String { ProcessInfo.processInfo.environment["W16I_STAGE"] ?? "after" }
    static var folder: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["W16I_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("compare", isDirectory: true)
    }

    @Observable final class Tip { var frame: CGRect? }

    private final class Page: MiniApp {
        let id: String, name = "Exemplo", tagline = "Exemplo", symbolName = "star", accentColor = Color.blue
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        init(_ id: String) { self.id = id }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { nil }
    }

    /// The main window as the app makes it: its key routing on, around the Radar of the main window.
    static func makeWindow(size: NSSize, radar: TickerHUDController) -> NSWindow {
        let window = MainShellWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                                     backing: .buffered, defer: false)
        window.routeKey = { [weak window] event in
            guard let window else { return false }
            return MainRadarKeys.route(event, in: window, place: .radar, radar: radar)
        }
        return window
    }

    @Test func pictures() async throws {
        _ = NSApplication.shared
        let suite = "minibox.test.w16i.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let reader = TickerReader(defaults: defaults) { _, prompt in
            prompt.contains("?")
                ? #"{"veredito":"precisa","frase":"Uma pergunta inventada para o teste.","motivo":"inventado","falta":[],"fatos":[],"trecho":""}"#
                : #"{"veredito":"saber","frase":"Uma novidade inventada para o teste.","motivo":"inventado","falta":[],"fatos":[],"trecho":""}"#
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.isHUDVisible = false
        config.displayScale.set(readingScale: 1.0, density: .balanced, persist: false)
        let floating = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                           place: .floating, defaults: defaults, reader: reader)
        let main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)
        let cards: [(String, String, [TickerCardAction])] = [
            ("Publico a nota inventada da trilha nova?", "Agente de teste", [.init(id: "yes", label: "Publicar", style: .primary),
                                                                           .init(id: "no", label: "Esperar")]),
            ("Qual horário inventado fica para o treino?", "Agenda de teste", [.init(id: "am", label: "7h", style: .primary),
                                                                             .init(id: "pm", label: "18h")]),
            ("O relatório inventado da semana ficou pronto.", "Relatórios de teste", []),
            ("A cópia inventada terminou sem erros.", "Backup de teste", []),
        ]
        for (text, source, actions) in cards {
            let item = try #require(store.post(text: text, source: source,
                                               interaction: actions.isEmpty ? nil : TickerInteractionState(actions: actions)))
            _ = await reader.waitForReading(item, seconds: 5)
        }

        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        for id in ["ticker", "prism", "snapshot"] { registry.register(Page(id)) }
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { store.pendingActionItems.count }, problems: { 0 })
        navigation.open(.radar)
        main.present(.list)
        let metrics = config.displayScale.metrics
        let size = NSSize(width: 1440, height: 900)
        let lens = try #require(TickerRadarChrome.lenses.first { $0.mode == .focus })
        let tipText = lens.name + " · " + lens.shortcut
        let tip = Tip()

        let scene = ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.13, green: 0.20, blue: 0.36), Color(red: 0.55, green: 0.42, blue: 0.48)],
                           startPoint: .top, endPoint: .bottom)
            MainWindowView(navigation: navigation, updater: .shared, onSearch: {}, placeView: { place, _ in
                place == .radar ? AnyView(TickerSurfaceView(controller: main, floatingRadar: floating)) : nil
            }) { EmptyView() }
                .environment(\.mainGlassNativeBlur, false)
                .environment(\.miniboxShellNativeBlur, false)
            TipOverlay(tip: tip, text: tipText, size: size)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, .dark)
        .environment(\.miniboxAppearanceLevel, MiniBoxTransparency.glass.level)
        .environment(\.miniboxDesktopLuminance, 0.25)
        .environment(\.miniboxScale, metrics).font(metrics.font(.body))

        let host = NSHostingView(rootView: scene)
        let window = Self.makeWindow(size: size, radar: main)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        NSApp.perform(Selector(("accessibilitySetEnhancedUserInterfaceAttribute:")), with: NSNumber(value: true))
        func settle() async throws {
            for _ in 0..<10 {
                host.layoutSubtreeIfNeeded()
                _ = host.accessibilityChildren()
                try await Task.sleep(for: .milliseconds(90))
            }
        }
        try await settle()

        // The key 3, sent to the window as AppKit sends it.
        let three = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                  windowNumber: window.windowNumber, context: nil, characters: "3",
                                                  charactersIgnoringModifiers: "3", isARepeat: false, keyCode: 20))
        window.sendEvent(three)
        try await settle()
        print("W16I stage=\(Self.stage) lens after key 3: \(main.layout.view.title)")

        // The Foco button's frame, from the window's own accessibility tree, for the tooltip the app shows on hover.
        tip.frame = try #require(Self.frame(of: lens.name, in: host), "No button named \(lens.name)")
        try await settle()

        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try #require(rep.representation(using: .png, properties: [:]))
            .write(to: Self.folder.appendingPathComponent("\(Self.stage)-main-key3-foco-tooltip-1440x900@2x.png"))
    }

    /// The accessibility frame of the element named `label`, in the window's top-left coordinates.
    static func frame(of label: String, in host: NSView) -> CGRect? {
        var visited = Set<ObjectIdentifier>()
        func find(_ element: Any, depth: Int) -> CGRect? {
            guard depth < 80 else { return nil }
            let object = element as AnyObject
            guard visited.insert(ObjectIdentifier(object)).inserted else { return nil }
            if let name = (object as? NSObject)?.value(forKey: "accessibilityLabel") as? String, name == label,
               let screen = object.accessibilityFrame?(), screen.width > 0, let window = host.window {
                let inWindow = window.convertFromScreen(screen)
                return CGRect(x: inWindow.minX, y: host.bounds.height - inWindow.maxY, width: inWindow.width, height: inWindow.height)
            }
            for child in (object.accessibilityChildren?() ?? nil) ?? [] {
                if let found = find(child, depth: depth + 1) { return found }
            }
            return nil
        }
        return find(host, depth: 0)
    }
}

/// The tooltip pill the app shows on hover, placed by the app's own rule (below the segment), over the found button.
private struct TipOverlay: View {
    @Environment(\.miniboxScale) private var metrics
    let tip: RadarW16IRenderTests.Tip
    let text: String
    let size: NSSize

    var body: some View {
        if let control = tip.frame {
            let pill = MiniBoxTooltipPill(text: text, maxWidth: 360 * metrics.text)
            let pillSize = NSHostingView(rootView: pill.environment(\.miniboxScale, metrics)).fittingSize
            let screen = CGRect(origin: .zero, size: size)
            let anchor = CGRect(x: control.minX, y: size.height - control.maxY, width: control.width, height: control.height)
            let origin = MiniBoxTooltipPlacement.origin(anchor: anchor, size: pillSize, visible: screen, side: .bottom)
            pill.fixedSize().offset(x: origin.x, y: size.height - origin.y - pillSize.height).allowsHitTesting(false)
        }
    }
}
