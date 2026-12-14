import AppKit
import Foundation
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCatalog
@testable import MiniBoxCore
@testable import PrismTool
@testable import SnapShotTool
@testable import TickerTool

@MainActor @Suite("Main window, menu and search", .serialized)
struct MainWindowTests {
    private func makeRegistry(_ body: (MiniAppRegistry, UserDefaults) throws -> Void) throws {
        let suite = "minibox.test.main.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        MiniBoxCatalog.registerAll(into: registry)
        try body(registry, defaults)
    }

    // MARK: Navigation

    @Test("The window comes back to the last place, and an app that is off has no place")
    func remembersPlace() throws {
        try makeRegistry { registry, defaults in
            let first = MainNavigation(registry: registry, defaults: defaults)
            #expect(first.place == .radar)
            #expect(first.tools == [.radar, .chat, .studio, .snapshot, .replay])
            first.open(.snapshot)
            let second = MainNavigation(registry: registry, defaults: defaults)
            #expect(second.place == .snapshot)
            registry.setEnabled(false, for: "snapshot")
            #expect(second.place == .radar)
            #expect(second.tools == [.radar, .chat, .studio])
            registry.setEnabled(true, for: "snapshot")
            #expect(second.place == .snapshot)
            for id in ["ticker", "prism", "snapshot"] { registry.setEnabled(false, for: id) }
            #expect(second.place == .settings)
        }
    }

    @Test("Estúdio and Replay are first-class pills: Radar · Chat · Estúdio · SnapShot · Replay")
    func studioAndReplayPlaces() throws {
        #expect(MainPlace.allCases.filter { $0 != .settings }.map(\.name) == ["Radar", "Chat", "Estúdio", "SnapShot", "Replay"])
        #expect(MainPlace.studio.appID == "prism")
        #expect(MainPlace.replay.appID == "snapshot")
        #expect(MainPlace.studio.symbol == "wand.and.stars")
        #expect(MainPlace.replay.symbol == "clock.arrow.circlepath")
        #expect(MainPlace.allCases.filter { $0 != .settings }.map(\.shortcutLabel) == ["⌃1", "⌃2", "⌃3", "⌃4", "⌃5"])
        for place in MainPlace.allCases {
            #expect(NSImage(systemSymbolName: place.symbol, accessibilityDescription: nil) != nil)
        }
        try makeRegistry { registry, defaults in
            let navigation = MainNavigation(registry: registry, defaults: defaults)
            navigation.open(.studio)
            #expect(MainNavigation(registry: registry, defaults: defaults).place == .studio)
            // Estúdio lives in the Chat app: with the Chat off it has no pill.
            registry.setEnabled(false, for: "prism")
            #expect(!navigation.tools.contains(.studio))
            #expect(navigation.place == .radar)
            // The real apps give both places a view.
            let snapshot = try #require(registry.app(withID: "snapshot"))
            let chat = try #require(registry.app(withID: "prism"))
            #expect(MainPlaceViews.standard(.replay, snapshot) != nil)
            #expect(MainPlaceViews.standard(.studio, chat) != nil)
            #expect(MainPlaceViews.standard(.studio, snapshot) == nil)
        }
    }

    @Test("The rail counts open questions and settings to repair, and nothing else")
    func counts() throws {
        try makeRegistry { registry, defaults in
            let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 3 }, problems: { 2 })
            let shown = MainPlace.allCases.map(navigation.count)
            #expect(shown == [3, 0, 0, 0, 0, 2])
            registry.setEnabled(false, for: "ticker")
            #expect(navigation.count(.radar) == 0)
        }
    }

    @Test("⌃1 to ⌃5 and ⌘, go to the places from the main menu")
    func menuShortcuts() throws {
        var opened: [MainPlace?] = []
        var commands = AppCommands()
        commands.open = { opened.append($0) }
        let menu = NSMenu.main(commands: commands)
        let items = menu.items.compactMap(\.submenu).flatMap(\.items)
        let keys = [("1", NSEvent.ModifierFlags.control), ("2", .control), ("3", .control), ("4", .control), ("5", .control), (",", .command)]
        for (key, modifiers) in keys {
            let item = try #require(items.first { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == modifiers })
            let action = try #require(item.action)
            _ = item.target?.perform(action)
        }
        #expect(opened == [.radar, .chat, .studio, .snapshot, .replay, .settings])
        let search = items.first { $0.keyEquivalent == "k" }
        #expect(search?.title == "Buscar em tudo…")
    }

    // MARK: Window

    @Test("The window keeps its place, and comes back when its screen is gone")
    func recoversFrame() {
        let laptop = NSRect(x: 0, y: 0, width: 1440, height: 860), desk = NSRect(x: 1440, y: 0, width: 2560, height: 1400)
        let onDesk = NSRect(x: 2000, y: 200, width: 1200, height: 800)
        #expect(MainWindowController.recovered(onDesk, screens: [laptop, desk]) == onDesk)
        let back = MainWindowController.recovered(onDesk, screens: [laptop])
        #expect(laptop.contains(back))
        #expect(back.size == onDesk.size)
        // The body is visible, but the header is above the screen, so nobody could move it.
        let tooHigh = NSRect(x: 100, y: 400, width: 1000, height: 700)
        let lowered = MainWindowController.recovered(tooHigh, screens: [laptop])
        #expect(lowered.maxY == laptop.maxY)
        // Half outside at the side is pulled cleanly back inside the visible screen.
        let aside = NSRect(x: 900, y: 100, width: 1000, height: 700)
        let clampedAside = MainWindowController.recovered(aside, screens: [laptop])
        #expect(laptop.contains(clampedAside))
        #expect(clampedAside.maxX == laptop.maxX)
        let tiny = MainWindowController.recovered(NSRect(x: 10, y: 10, width: 300, height: 200), screens: [laptop])
        #expect(tiny.size == MainWindowController.minimum)
        #expect(MainWindowController.recovered(onDesk, screens: []) == onDesk)
    }

    @Test("Three-monitor setup with negative ultrawide and vertical monitor never opens half off-screen")
    func recoversThreeMonitorOffscreenFrames() {
        let builtIn = NSRect(x: 0, y: 0, width: 1512, height: 949)
        let ultrawide = NSRect(x: -524, y: 982, width: 2560, height: 1080)
        let verticalBenQ = NSRect(x: 2036, y: -22, width: 1080, height: 1875)
        let screens = [builtIn, ultrawide, verticalBenQ]

        // Real saved frame sticking 8pt past BenQ's right edge (3124 > 3116) is clamped inside BenQ.
        let benQSpill = NSRect(x: 2044, y: 924, width: 1080, height: 893)
        let recoveredBenQ = MainWindowController.recovered(benQSpill, screens: screens)
        #expect(verticalBenQ.contains(recoveredBenQ))

        // Straddling the ultrawide/BenQ seam (half off-screen on each) pulls cleanly onto the dominant monitor.
        let straddling = NSRect(x: 1500, y: 1100, width: 1080, height: 800)
        let recoveredStraddle = MainWindowController.recovered(straddling, screens: screens)
        #expect(screens.contains { $0.contains(recoveredStraddle) })

        // Summoning onto the pointer's screen (ultrawide or built-in) centers cleanly inside it instead of staying stranded on BenQ.
        let summonedUltrawide = MainWindowController.recovered(benQSpill, screens: screens, preferredScreen: ultrawide)
        #expect(ultrawide.contains(summonedUltrawide))

        let summonedBuiltIn = MainWindowController.recovered(benQSpill, screens: screens, preferredScreen: builtIn)
        #expect(builtIn.contains(summonedBuiltIn))

        let minimums = [MainWindowController.minimum, CGSize(width: 560, height: 440)]
        let frames = MiniBoxWindowLayout.arranged(minimums: minimums, in: ultrawide)
        #expect(frames.count == 2 && !frames[0].intersects(frames[1]))
        #expect(frames.allSatisfy { ultrawide.contains($0) })
        let small = CGRect(x: -800, y: -400, width: 640, height: 480)
        #expect(MiniBoxWindowLayout.recovered(frames[0], screens: [small], minimum: minimums[0]) == small)
    }

    // MARK: Menu

    @Test("The menu is short, has each shortcut and keeps the rare options out")
    func menuList() throws {
        try makeRegistry { registry, _ in
            let commands = AppCommands()
            let captures = (0..<12).map { index in
                SavedScreenshot(id: "\(index)", url: URL(fileURLWithPath: "/tmp/\(index).png"), filename: "\(index).png", createdAt: Date(),
                                pixelWidth: 100, pixelHeight: 50, fileSizeBytes: 1)
            }
            let entries = MenuEntry.all(registry: registry, commands: commands, update: .idle, version: "v1.2.3", captures: captures)
            let titles = entries.filter { $0.kind == .action }.map(\.title)
            #expect(titles.count <= 17)
            #expect(entries.first { $0.title == "Organizar janelas" }?.symbol == "square.grid.2x2")
            #expect(titles.first == "Chat vazio")
            #expect(titles.contains("Capturar a tela"))
            #expect(titles.contains("Conectar uma IA (copia a instrução)"))
            #expect(titles.last == "Sair do MiniBox")
            let recent = try #require(entries.first { !$0.children.isEmpty })
            #expect(recent.children.count == 8)
            for id in MenuEntry.directIDs {
                let isKnown = registry.apps.contains { $0.menuActions.contains { $0.id == id } }
                #expect(isKnown, "\(id) left the app, so the menu lost it")
            }
            let chatEntry = try #require(entries.first { $0.title == "Chat vazio" })
            let chat = try #require(chatEntry.hotkey)
            #expect(chat.displayString == "⇧⌘E")

            registry.setEnabled(false, for: "ticker")
            registry.setEnabled(false, for: "snapshot")
            let less = MenuEntry.all(registry: registry, commands: commands, update: .idle, version: "v1", captures: captures).map(\.title)
            #expect(!less.contains { $0.contains("Radar") || $0.contains("captura") })
        }
    }

    @Test("A new version is the first line of the menu, and a running one cannot be clicked")
    func menuUpdate() throws {
        try makeRegistry { registry, _ in
            let version = try #require(SemanticVersion(parsing: "9.8.7"))
            let page = try #require(URL(string: "https://example.com"))
            let release = MiniBoxReleaseInfo(version: version, tagName: "v9.8.7", title: "9.8.7", releaseNotes: "", htmlURL: page)
            var installs = 0
            var commands = AppCommands()
            commands.installUpdate = { installs += 1 }
            let ready = MenuEntry.all(registry: registry, commands: commands, update: .available(release), version: "v1", captures: [])
            #expect(ready[0].title == "Instalar a versão v9.8.7 e reabrir")
            ready[0].perform()
            #expect(installs == 1)
            let state = MiniBoxUpdateState.downloading(release: release, progress: 0.42, bytesReceived: 1, totalBytes: 2)
            let running = MenuEntry.all(registry: registry, commands: commands, update: state, version: "v1", captures: [])
            #expect(running[0].kind == .note)
            #expect(running[0].title.contains("42%"))
        }
    }

    // MARK: Search

    @Test("Sending a question from Radar starts a visible turn instead of opening a draft")
    func radarCommandSends() async throws {
        _ = NSApplication.shared
        let suite = "minibox.test.command.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        let radar = TickerMiniApp(startServerAutomatically: false)
        let prism = PrismMiniApp()
        registry.register(radar)
        registry.register(prism)
        AppRegistration.connectRadarAndChat(in: registry)
        let command = await MiniBoxCapsuleIntentRouter.route(utterance: "Organizar janelas", activePendingItem: nil)
        #expect(command == .arrangeWindows)
        let question = "Como se forma um arco-íris?"
        await radar.mainRadar.routeCommand?(question, nil, 0)
        let window = try #require(prism.chat.floating)
        let session = window.session
        defer {
            session.cancel()
            window.host?.close()
            PrismSessionStore.shared.deleteSession(id: session.sessionID)
        }
        #expect(window.isOnScreen)
        #expect(session.commandText.isEmpty)
        #expect(!session.isTickerDraft)
        #expect(session.workspacePath == nil)
        #expect(session.turns.map(\.prompt) == [question])
        #expect(session.turns.first?.isRunning == true)
    }

    @Test("The search finds actions without accents, with old words and in English")
    func searchWords() throws {
        try makeRegistry { registry, defaults in
            let search = MiniBoxCommandSearch.shared
            let navigation = MainNavigation(registry: registry, defaults: defaults)
            AppSearch.register(registry: registry, navigation: navigation, commands: AppCommands(), captures: SnapShotStorage(defaults: defaults, customFolder: FileManager.default.temporaryDirectory.appendingPathComponent("minibox.test.captures")))
            defer { for id in ["minibox.shell.actions", "minibox.shell.screenshots"] { search.unregisterProvider(id: id) } }
            let model = CommandPaletteModel()
            for (words, id) in [("ajustes", "place.settings"), ("atualizacao", "action.update"), ("print screen", "action.snapshot.region"),
                                ("config", "place.settings"), ("diagram", "action.prism.diagram"), ("changelog", "action.news"),
                                ("esconder", "action.ticker.toggle"), ("CENTRAL", "action.center")] {
                model.query = words
                let top = model.results.prefix(6).map(\.id)
                #expect(top.contains(id), "\(words) → \(top)")
                #expect(model.selectedID == model.results.first?.id)
            }
            model.query = "Organizar janelas"
            #expect(model.selectedID == "action.arrange")
            model.query = "🦋"
            #expect(model.selectedID == "prism.quickchat.ask")
            model.reset()
            let first = model.sections.first
            #expect(first?.title == "Comece por aqui")
            #expect(first?.items.first?.id == "action.prism")
            let ids = model.results.map(\.id)
            #expect(Set(ids).count == ids.count)
        }
    }

    @Test("Arrows go around, Tab filters and Escape goes back one step at a time")
    func searchKeyboard() {
        let search = MiniBoxCommandSearch.shared, id = "test.palette.\(UUID())"
        search.registerProvider(id: id) { query in
            ["Zebra um", "Zebra dois", "Zebra três"].enumerated().compactMap { index, title in
                MiniBoxCommandSearch.matchScore(query: query, title: title).map {
                    MiniBoxSearchResult(id: "\(id).\(index)", title: title, subtitle: "", category: index == 2 ? .screenshot : .ticker, symbolName: "star", score: $0) {}
                }
            }
        }
        defer { search.unregisterProvider(id: id) }
        let model = CommandPaletteModel()
        model.query = "zebra tres"
        #expect(model.selected?.title == "Zebra três")
        model.query = "zebra"
        let count = model.results.count
        #expect(count >= 3)
        model.refresh()
        let start = model.selectedID
        model.move(-1)
        #expect(model.selectedID == model.results.last?.id)
        model.move(1)
        #expect(model.selectedID == start)
        model.category = .screenshot
        let kinds = Set(model.results.map(\.category))
        #expect(kinds == [.screenshot])
        let steps = [model.goBack(), model.goBack(), model.goBack()]
        #expect(steps == [true, true, false])
    }

    // MARK: Captures

    /// Its trash is a folder of the test, not the one of the user.
    private final class TestTrash: FileManager, @unchecked Sendable {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("minibox.test.trash.\(UUID().uuidString)")
        override func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
            try createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appendingPathComponent(url.lastPathComponent)
            try moveItem(at: url, to: target)
            resultingItemURL?.pointee = target as NSURL
        }
    }

    @Test("A deleted capture comes back with one click")
    func undoDelete() throws {
        let suite = "minibox.test.trash.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let files = TestTrash()
        let folder = files.temporaryDirectory.appendingPathComponent("minibox.test.captures.\(UUID().uuidString)")
        defer {
            defaults.removePersistentDomain(forName: suite)
            for url in [folder, files.folder] { try? files.removeItem(at: url) }
        }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appendingPathComponent("a.png"))
        let storage = SnapShotStorage(defaults: defaults, fileManager: files, customFolder: folder)
        let item = try #require(storage.items.first)
        storage.delete(item)
        #expect(storage.items.isEmpty)
        #expect(storage.canUndoDelete)
        storage.undoDelete()
        #expect(storage.items.map(\.filename) == ["a.png"])
        #expect(!storage.canUndoDelete)
    }
}
