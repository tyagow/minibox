import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// Pictures of every way into Teatro, with invented cards only, on a 1440 × 900 and a 1280 × 800 screen:
/// the main window with its Radar, the detached Radar (thin bar, compact list, Foco) and Teatro right after it opens.
/// `THEATER_ENTRY_DIR=/tmp/w14t/compare THEATER_ENTRY_TAG=before ./scripts/test.sh --filter TheaterEntryRender`,
/// then the same with `after`: the second run also writes `before | after` pairs.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["THEATER_ENTRY_DIR"] != nil))
struct TheaterEntryRenderTests {
    private final class PreviewApp: MiniApp {
        let id: String, name = "Exemplo", tagline = "Exemplo", symbolName = "star", accentColor = Color.blue
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        let page: AnyView
        init(id: String, page: AnyView) { self.id = id; self.page = page }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { page }
    }

    /// The screens, after the menu bar.
    static let screens: [(name: String, visible: NSRect)] = [(1440, 900), (1280, 800)].map { w, h in
        ("\(w)x\(h)", NSRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h) - 25))
    }

    /// The size the main window opens at on that screen (`MainWindowController.makeWindow`).
    static func mainWindow(_ visible: NSRect) -> NSSize {
        NSSize(width: min(1240, MiniBoxWindowLayout.grid(visible.width * 0.88)), height: min(800, MiniBoxWindowLayout.grid(visible.height * 0.88)))
    }

    /// The frame Teatro takes when the user last left it at 960 × 640 (a common resize after a first open).
    static func reopened(_ visible: NSRect) -> NSSize {
        let saved = NSRect(x: visible.midX - 480, y: visible.midY - 320, width: 960, height: 640)
        return TickerTheaterWindowController.diretorFrame(saved, in: visible).size
    }

    private static var folder: URL {
        get throws { URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["THEATER_ENTRY_DIR"])) }
    }
    private static var tag: String { ProcessInfo.processInfo.environment["THEATER_ENTRY_TAG"] ?? "before" }

    private static func bitmap(_ view: some View, _ size: NSSize) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        for _ in 0..<12 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(70))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        window.close()
        return rep
    }

    private static func png(_ image: NSImage) throws -> Data {
        try #require(image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:]))
    }

    /// Writes `raw/<tag>-<name>.png`; on the `after` run also `<name>.png` with before on the left and after on the right.
    private static func write(_ rep: NSBitmapImageRep, _ name: String, label: String) throws {
        let raw = try folder.appendingPathComponent("raw")
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        let mine = raw.appendingPathComponent("\(tag)-\(name).png")
        try #require(rep.representation(using: .png, properties: [:])).write(to: mine)
        let before = raw.appendingPathComponent("before-\(name).png")
        guard tag == "after", let old = NSImage(contentsOf: before), let new = NSImage(contentsOf: mine) else { return }
        let gap: CGFloat = 32, top: CGFloat = 72
        let size = NSSize(width: old.size.width + new.size.width + gap * 3, height: max(old.size.height, new.size.height) + top + gap)
        let canvas = NSImage(size: size)
        canvas.lockFocus()
        NSColor(srgbRed: 0.05, green: 0.06, blue: 0.08, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        let ink: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16, weight: .semibold), .foregroundColor: NSColor.white]
        old.draw(in: NSRect(x: gap, y: size.height - top - old.size.height, width: old.size.width, height: old.size.height))
        let right = gap * 2 + old.size.width
        new.draw(in: NSRect(x: right, y: size.height - top - new.size.height, width: new.size.width, height: new.size.height))
        (label as NSString).draw(at: NSPoint(x: gap, y: size.height - 30), withAttributes: ink)
        ("Antes · \(Int(old.size.width))×\(Int(old.size.height))" as NSString)
            .draw(at: NSPoint(x: gap, y: size.height - top + 10), withAttributes: ink)
        ("Depois · \(Int(new.size.width))×\(Int(new.size.height))" as NSString)
            .draw(at: NSPoint(x: right, y: size.height - top + 10), withAttributes: ink)
        canvas.unlockFocus()
        try png(canvas).write(to: try folder.appendingPathComponent("\(name).png"))
    }

    private nonisolated static func answer(_ verdict: String, _ sentence: String) -> String {
        #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"invented","falta":[],"fatos":[],"trecho":""}"#
    }

    @Test func radarsAndTheater() async throws {
        let suite = "minibox.test.theater-entry.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let readings: [(String, String)] = [
            ("Renovar o domínio", Self.answer("precisa", "O domínio da loja de teste vence em 3 dias; renovar custa R$ 89.")),
            ("Trocar a fonte", Self.answer("precisa", "O app de exemplo quer trocar a fonte dos títulos; nada quebra.")),
            ("Fila de e-mails", Self.answer("saber", "A fila de e-mails de teste caiu de 1.200 para 40 mensagens.")),
        ]
        let reader = TickerReader { _, prompt in
            readings.first { prompt.contains($0.0) }?.1 ?? Self.answer("saber", "Atualização inventada para o teste.")
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        let floating = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                           place: .floating, defaults: defaults, reader: reader)
        let main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)
        store.post(text: "Fila de e-mails de teste normalizada", fullContent: "A fila caiu de 1.200 para 40 mensagens.", source: "Mail Bot")
        store.post(text: "Trocar a fonte dos títulos do app de exemplo?", source: "Design Bot",
                   interaction: .init(actions: [.init(id: "y", label: "Trocar"), .init(id: "n", label: "Manter")]))
        store.post(text: "Renovar o domínio da loja de teste?", fullContent: "O domínio vence em 3 dias. Renovar custa R$ 89 por ano.",
                   source: "Infra Demo", priority: .urgent,
                   interaction: .init(actions: [.init(id: "ok", label: "Renovar", style: .primary), .init(id: "no", label: "Depois")]))
        for item in store.activeItems { _ = await reader.waitForReading(item, seconds: 5) }

        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        registry.register(PreviewApp(id: "ticker", page: AnyView(TickerSurfaceView(controller: main, floatingRadar: floating))))
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { store.pendingActionItems.count })
        navigation.open(.radar)
        func mainWindow() -> some View {
            MainWindowView(navigation: navigation, updater: .shared, onSearch: {}) { EmptyView() }
                .environment(\.mainGlassNativeBlur, false)
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 8) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 12) } }
                        .frame(height: 12).padding(.leading, 14).padding(.top, MainGlassPalette.barHeight(MiniBoxScaleMetrics(text: 1)) / 2 - 6)
                }
                .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1))
        }
        func detached() -> some View {
            TickerSurfaceView(controller: floating).environment(\.miniboxShellNativeBlur, false)
        }

        for screen in Self.screens {
            let window = Self.mainWindow(screen.visible)
            for (view, label) in [(TickerHUDPresentation.list, "Lista"), (.focus, "Foco")] {
                main.closeDetail()
                main.present(view)
                try Self.write(try await Self.bitmap(mainWindow(), window), "main-\(label.lowercased())-\(screen.name)",
                               label: "Janela principal · Radar · \(label) · tela \(screen.name)")
            }
            let detachedSize = screen.name == "1440x900" ? NSSize(width: 520, height: 700) : NSSize(width: 460, height: 620)
            for (view, label) in [(TickerHUDPresentation.list, "Lista compacta"), (.focus, "Foco")] {
                floating.closeDetail()
                floating.present(view)
                try Self.write(try await Self.bitmap(detached(), detachedSize), "detached-\(view.rawValue)-\(screen.name)",
                               label: "Radar destacado · \(label) · tela \(screen.name)")
            }
            try Self.write(try await Self.bitmap(detached(), NSSize(width: detachedSize.width, height: 48)), "detached-bar-\(screen.name)",
                           label: "Radar destacado · barra fina · tela \(screen.name)")
        }

        // Teatro right after it opens: the first time (opening size) and after the user once left it at 960 × 640.
        let rig = try await TheaterDirectorRenderTests().rig(ai: true)
        defer { rig.cleanup() }
        for screen in Self.screens {
            let sizes = [("primeira", TickerTheaterWindowController.openingSize(in: screen.visible)),
                         ("reaberto", Self.reopened(screen.visible))]
            for (name, size) in sizes {
                let stage = TickerTheaterStageView(itemID: rig.item.id, controller: rig.hud, onToggleNativeFullScreen: {}, onClose: {})
                    .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1))
                    .environment(\.miniboxShellNativeBlur, false)
                try Self.write(try await Self.bitmap(stage, size), "teatro-\(name)-\(screen.name)",
                               label: "Teatro ao abrir · \(name == "primeira" ? "1ª vez" : "reaberto") · tela \(screen.name)")
            }
        }
    }

    /// The AS-IS and TO-BE flowcharts of `flow.md`, drawn by MiniBox's own Mermaid view:
    /// `THEATER_ENTRY_FLOW=/tmp/w14t/flow.md THEATER_ENTRY_DIR=/tmp/w14t/compare ./scripts/test.sh --filter TheaterEntryRender`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEATER_ENTRY_FLOW"] != nil))
    func flowDiagrams() async throws {
        let flow = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["THEATER_ENTRY_FLOW"]))
        let text = try String(contentsOf: flow, encoding: .utf8)
        let blocks = text.components(separatedBy: "```mermaid\n").dropFirst().compactMap { $0.components(separatedBy: "```").first }
        try #require(blocks.count == 2)
        for (name, source) in zip(["flow-as-is", "flow-to-be"], blocks) {
            // The native view reads nodes and edges; class lines only color the bad steps in other renderers.
            let plain = source.components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("classDef") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("class ") }
                .joined(separator: "\n")
            let diagram = try #require(MiniBoxDiagram(mermaid: plain), "\(name) does not parse")
            let view = MiniBoxDiagramView(diagram, source: plain, accent: MiniBoxTheme.PlaceAccent.radar.color)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: NSColor(srgbRed: 0.05, green: 0.06, blue: 0.08, alpha: 1)))
                .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1))
            let rep = try await Self.bitmap(view, NSSize(width: 1400, height: name == "flow-as-is" ? 820 : 760))
            try #require(rep.representation(using: .png, properties: [:])).write(to: try Self.folder.appendingPathComponent("\(name).png"))
        }
    }
}
