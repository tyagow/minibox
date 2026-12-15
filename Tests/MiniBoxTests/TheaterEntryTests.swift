import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// Tiago: "this Teatro mode is great, I want to enter it more easily; I think it took 3 clicks … I had to go from the
/// Radar to 'expand in Teatro', which went to Teatro, and then again." These tests pin the one way in:
/// one call opens Teatro, every Radar window has a "Teatro" icon in its top bar and ⌘⇧T at window level, nothing inside
/// Teatro reopens Teatro, one controller speaks for Teatro, and a reopen is never smaller than the Diretor needs.
@MainActor @Suite(.serialized)
struct TheaterEntryTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func source(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    static func swiftSources() throws -> [(path: String, text: String)] {
        let sources = root.appendingPathComponent("Sources")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        return try files.map { url in
            (url.path.replacingOccurrences(of: root.path + "/", with: ""), try String(contentsOf: url, encoding: .utf8))
        }
    }

    static func count(_ needle: String, in text: String) -> Int { text.components(separatedBy: needle).count - 1 }

    // MARK: One entry point

    @Test func onlyOpenTheaterOpensTheTheaterWindow() throws {
        let calls = try Self.swiftSources().flatMap { file in
            Array(repeating: file.path, count: Self.count("TickerTheaterWindowController.shared.open(", in: file.text))
        }
        #expect(calls == ["Sources/TickerTool/TickerTheaterEntry.swift"])
        let entry = try Self.source("Sources/TickerTool/TickerTheaterEntry.swift")
        let body = try #require(entry.components(separatedBy: "func openTheater(").last?.components(separatedBy: "\n    }").first)
        #expect(body.contains("TickerTheaterWindowController.shared.open(item: item, controller: theaterController"))
    }

    @Test func oneNameAndOneIcon() throws {
        #expect(NSImage(systemSymbolName: MiniBoxTheaterEntry.symbol, accessibilityDescription: nil) != nil)
        #expect(MiniBoxTheaterEntry.title == "Teatro")
        #expect(MiniBoxTheaterEntry.keycap == "⌘⇧T")
        // The fill-the-window picture never stands for Teatro.
        #expect(MiniBoxTheaterEntry.symbol != "arrow.up.left.and.arrow.down.right")
        for file in try Self.swiftSources() {
            #expect(!file.text.contains("Expandir no Teatro"), "\(file.path) keeps an old name")
            // W16W: the one exception is the Foco card's mask, named once, in the entry (Tiago, 2026-12-15).
            let maskName = file.path == "Sources/TickerTool/TickerTheaterEntry.swift" ? 1 : 0
            #expect(Self.count("Abrir no Teatro", in: file.text) == maskName, "\(file.path) keeps an old name")
            if file.path.hasPrefix("Sources/TickerTool/") {
                #expect(!file.text.contains("rectangle.expand.vertical"), "\(file.path) keeps the old Teatro icon")
            }
        }
        // The pills of the shared canvas and the local prototype stage use the same name and icon.
        for path in ["Sources/MiniBoxCore/MiniBoxVisualCanvasView.swift", "Sources/MiniBoxCore/MiniBoxLocalPrototypeStage.swift"] {
            let text = try Self.source(path)
            #expect(!text.contains("\"Teatro\", symbol: \"arrow.up.left.and.arrow.down.right\""), "\(path)")
            #expect(!text.contains("help: \"Teatro\""), "\(path)")
            #expect(text.contains("MiniBoxTheaterEntry.symbol"), "\(path)")
        }
    }

    // MARK: A visible Teatro icon in the top bar of both Radars

    @Test func everyRadarTopBarHasTheTeatroIcon() throws {
        let surface = try Self.source("Sources/TickerTool/TickerSurfaceView.swift")
        let header = try #require(surface.components(separatedBy: "private func windowHeader(").last?.components(separatedBy: "\n    }\n").first)
        #expect(header.contains("TickerTheaterButton(controller: controller)"), "detached Radar header")
        let bar = try #require(surface.components(separatedBy: "private func barContent(now: Date) -> some View").last?.components(separatedBy: "\n    }\n").first)
        #expect(bar.contains("TickerTheaterButton(controller: controller)"), "thin bar")
        // The main window's Radar puts the same tool in the glass bar; the card tools no longer repeat it.
        #expect(surface.contains(".miniBoxPlaceTool(floating ? nil : controller.theaterPlaceTool)"))
        let cardTools = try #require(surface.components(separatedBy: "private var cardTools: some View").last?.components(separatedBy: "\n    }\n").first)
        #expect(!cardTools.contains("TickerTheaterButton") && !cardTools.contains("openTheater"))

        let fluid = try Self.source("Sources/TickerTool/TickerFluidViews.swift")
        #expect(fluid.contains("TickerTheaterButton(controller: controller)"), "fluid strip")
        #expect(fluid.contains("TickerTheaterButton(controller: controller, item: item)"), "fluid reading")

        // Both buttons name themselves through .miniBoxIconLabel(name:shortcut:side:).
        let entry = try Self.source("Sources/TickerTool/TickerTheaterEntry.swift")
        #expect(entry.contains("MiniBoxBarButton(TickerTheaterEntry.title, symbol: TickerTheaterEntry.symbol, keycap: TickerTheaterEntry.keycap"))
        let barButton = try Self.source("Sources/MiniBoxCore/MiniBoxPlaceBar.swift")
        #expect(barButton.contains(".miniBoxIconLabel(name: title, shortcut: keycap, side:"))
        let main = try Self.source("Sources/MiniBoxApp/MainWindowView.swift")
        #expect(main.contains("GlassGhostButton(symbol: tool.symbol, name: tool.name, shortcut: tool.shortcut)"))
        #expect(main.contains(".onPreferenceChange(MiniBoxPlaceToolsKey.self)"))
        #expect(main.contains(".miniBoxIconLabel(name: name, shortcut: shortcut, side: .bottom)"))
    }

    @Test func theTeatroButtonRendersAsASquareIcon() throws {
        let controller = try Rig().floating
        for scale in [1.0, 1.44] {
            let metrics = MiniBoxScaleMetrics(text: scale, density: scale == 1.44 ? .xl : .balanced)
            let renderer = ImageRenderer(content: TickerTheaterButton(controller: controller).fixedSize().environment(\.miniboxScale, metrics))
            let image = try #require(renderer.cgImage)
            #expect(image.width == image.height)
            #expect(image.width >= 28)
        }
    }

    // MARK: ⌘⇧T at window level

    @Test func commandShiftTIsTheOnlyShortcut() {
        #expect(TickerTheaterEntry.isShortcut(modifiers: [.command, .shift], key: "t"))
        #expect(TickerTheaterEntry.isShortcut(modifiers: [.command, .shift, .capsLock], key: "T"))
        #expect(!TickerTheaterEntry.isShortcut(modifiers: [.command, .shift, .option], key: "t"), "⌥⇧⌘T is the global Radar toggle")
        #expect(!TickerTheaterEntry.isShortcut(modifiers: [.command], key: "t"))
        #expect(!TickerTheaterEntry.isShortcut(modifiers: [.command, .shift], key: "f"))
    }

    @Test func everyRadarWindowHandlesCommandShiftT() throws {
        // TickerSurfaceView is the root of both the main window's Radar and the detached one.
        let surface = try Self.source("Sources/TickerTool/TickerSurfaceView.swift")
        #expect(Self.count(".tickerTheaterShortcut(controller)", in: surface) == 1)
        let fluid = try Self.source("Sources/TickerTool/TickerFluidViews.swift")
        #expect(Self.count(".tickerTheaterShortcut(controller", in: fluid) == 3, "strip, reading and lens")
        let entry = try Self.source("Sources/TickerTool/TickerTheaterEntry.swift")
        #expect(entry.contains("NSEvent.addLocalMonitorForEvents(matching: .keyDown)"))
        #expect(entry.contains("window === event.window, window.isKeyWindow"))
        // No focus-bound copy is left behind.
        for file in try Self.swiftSources() where file.path.hasPrefix("Sources/TickerTool/") {
            #expect(!file.text.contains(#".keyboardShortcut("t", modifiers: [.command, .shift])"#), "\(file.path)")
            #expect(!file.text.contains(#"key == "t""#), "\(file.path)")
        }
    }

    // MARK: Nothing inside Teatro reopens Teatro

    @Test func noTeatroPillInsideTeatro() throws {
        #expect(!TickerReadingView.showsTheaterEntry(desktop: false))
        #expect(TickerReadingView.showsTheaterEntry(desktop: true), "the desk card has no top bar")
        let theater = try Self.source("Sources/TickerTool/TickerTheaterWindow.swift")
        #expect(!theater.contains("desktop: true"))
        for line in theater.components(separatedBy: "\n") where line.contains("onToggleTheater:") {
            #expect(line.contains("onToggleTheater: nil"), "\(line)")
        }
        let reading = try Self.source("Sources/TickerTool/TickerReadingView.swift")
        #expect(!reading.contains("TickerTheaterWindowController"))
        #expect(Self.count("onToggleTheater: theaterAction", in: reading) == 3)
    }

    @Test func openingTheSameCardAgainKeepsTheStage() {
        let a = NSObject(), b = NSObject(), id = UUID()
        #expect(TickerTheaterWindowController.keepsStage(showing: id, through: a, opening: id, through: a))
        #expect(!TickerTheaterWindowController.keepsStage(showing: id, through: a, opening: UUID(), through: a))
        #expect(!TickerTheaterWindowController.keepsStage(showing: nil, through: nil, opening: id, through: a))
        #expect(!TickerTheaterWindowController.keepsStage(showing: id, through: b, opening: id, through: a))
    }

    // MARK: One controller for Teatro

    @Test func bothRadarsOpenTeatroThroughTheDetachedController() throws {
        let rig = try Rig()
        #expect(rig.floating.theaterController === rig.floating)
        rig.main.theaterOwner = rig.floating
        #expect(rig.main.theaterController === rig.floating)

        let suite = "minibox.test.theater-owner.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let app = TickerMiniApp(store: TickerStore(storageURL: url), config: TickerConfigStore(defaults: defaults),
                                startServerAutomatically: false)
        #expect(app.mainRadar.theaterController === app.hudController)
        #expect(app.hudController.theaterController === app.hudController)
    }

    // MARK: Which card Teatro opens

    @Test func withoutAnOpenCardTeatroOpensTheLeadCard() throws {
        let rig = try Rig()
        let store = rig.store
        store.post(text: "Backup de teste concluído", source: "Cron Demo")
        store.post(text: "Renovar o domínio da loja de teste?", source: "Infra Demo",
                   interaction: .init(actions: [.init(id: "ok", label: "Renovar"), .init(id: "no", label: "Depois")]))
        let question = try #require(store.items.first { $0.hasPendingInteraction })
        let report = try #require(store.items.first { !$0.hasPendingInteraction })

        // No card open, nothing classified yet: the first card that waits for an answer.
        #expect(rig.main.theaterTarget?.id == question.id)
        // An open card wins.
        rig.main.state.select(report.id, userInitiated: true)
        #expect(rig.main.theaterTarget?.id == report.id)
        // The other Radar keeps its own choice.
        #expect(rig.floating.theaterTarget?.id == question.id)
    }

    @Test func theRuleOrder() {
        func item(_ text: String, pending: Bool) -> TickerItem {
            TickerItem(text: text, source: "Demo", interaction: pending ? .init(actions: [.init(id: "a", label: "Sim")]) : nil)
        }
        let open = item("aberto", pending: false), front = item("frente", pending: false)
        let asked = item("pergunta", pending: true), needs = item("precisa", pending: false), news = item("novo", pending: false)
        let shown = [news, needs, asked]
        #expect(TickerTheaterEntry.target(selected: open, front: front, incoming: asked, waiting: [needs], shown: shown)?.id == open.id)
        #expect(TickerTheaterEntry.target(selected: nil, front: front, incoming: asked, waiting: [needs], shown: shown)?.id == front.id)
        #expect(TickerTheaterEntry.target(selected: nil, front: nil, incoming: asked, waiting: [needs], shown: shown)?.id == asked.id)
        #expect(TickerTheaterEntry.target(selected: nil, front: nil, incoming: news, waiting: [needs], shown: shown)?.id == needs.id)
        #expect(TickerTheaterEntry.target(selected: nil, front: nil, incoming: news, waiting: [], shown: shown)?.id == news.id)
        #expect(TickerTheaterEntry.target(selected: nil, front: nil, incoming: nil, waiting: [], shown: shown)?.id == asked.id)
        #expect(TickerTheaterEntry.target(selected: nil, front: nil, incoming: nil, waiting: [], shown: []) == nil)
    }

    // MARK: The size Teatro opens at

    static let screens: [NSRect] = [(1280, 800), (1440, 900), (1728, 1117)].map { NSRect(x: 0, y: 0, width: $0, height: $1 - 25) }

    @Test func theFirstOpenShowsTheDiretorRail() {
        for visible in Self.screens {
            let size = TickerTheaterWindowController.openingSize(in: visible)
            #expect(size.width >= TheaterDirectorType.railFrom, "\(visible.size) opens at \(size)")
            #expect(size.height >= 680, "\(visible.size) opens at \(size)")
        }
    }

    @Test func aSmallSavedFrameGrowsBackToTheDiretor() {
        for visible in Self.screens {
            let saved = NSRect(x: visible.midX - 480, y: visible.midY - 320, width: 960, height: 640)
            let frame = TickerTheaterWindowController.diretorFrame(saved, in: visible)
            #expect(frame.width >= TheaterDirectorType.railFrom, "\(visible.size): \(frame)")
            #expect(frame.height >= 680, "\(visible.size): \(frame)")
            #expect(visible.contains(frame), "\(visible.size): \(frame)")
            #expect(abs(frame.midX - saved.midX) <= 1 && abs(frame.midY - saved.midY) <= 1, "grows around its center")
        }
        // A frame in a corner grows inward and stays on the screen.
        let visible = Self.screens[0]
        let corner = TickerTheaterWindowController.diretorFrame(NSRect(x: 0, y: 0, width: 920, height: 600), in: visible)
        #expect(visible.contains(corner))
        #expect(corner.width >= TheaterDirectorType.railFrom)
        // A frame the user made larger is kept as it is.
        let large = NSRect(x: 40, y: 30, width: 1200, height: 740)
        #expect(TickerTheaterWindowController.diretorFrame(large, in: visible) == large)
        // A screen too small for the rail gets the opening size, never more than the screen.
        let small = NSRect(x: 0, y: 0, width: 1024, height: 615)
        let tight = TickerTheaterWindowController.diretorFrame(NSRect(x: 100, y: 100, width: 700, height: 500), in: small)
        #expect(small.contains(tight))
        #expect(tight.size == TickerTheaterWindowController.openingSize(in: small))
    }

    // MARK: Rig

    @MainActor struct Rig {
        let store: TickerStore
        let main: TickerHUDController
        let floating: TickerHUDController

        init() throws {
            let suite = "minibox.test.theater-entry.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
            store = TickerStore(storageURL: url)
            let config = TickerConfigStore(defaults: defaults)
            let reader = TickerReader { _, _ in nil }
            floating = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                           place: .floating, defaults: defaults, reader: reader)
            main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)
        }
    }
}
