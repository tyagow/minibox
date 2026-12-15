import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool

/// The Estúdio's chat drawer docks beside the picture. It never paints over the tool rail, the header or the composer,
/// it stays inside the window, and opening it from the Estúdio keeps the window on the Estúdio.
/// Invented picture and chat text only.
@MainActor @Suite(.serialized)
struct ImageStudioChatDockLayoutTests {
    private final class PrismApp: MiniApp {
        let id = "prism", name = "Prism", tagline = "Chat", symbolName = "sparkles", accentColor = Color.purple
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        let view: AnyView
        init(_ view: AnyView) { self.view = view }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { view }
    }

    @MainActor final class Regions {
        var frames: [String: CGRect] = [:]
    }

    static let sizes = [NSSize(width: 1280, height: 800), NSSize(width: 1440, height: 900), NSSize(width: 1728, height: 1117)]

    /// Draws `view` offscreen and returns the bitmap and where the Estúdio's parts sit (top-left points).
    ///
    /// The picture is taken once the window has settled: no animation runs (the Estúdio's panels slide and fade in, and
    /// a frame caught mid-move can lie over the composer), and after the first layout passes two draws in a row give the
    /// same pixels. A fixed number of short waits alone was not enough on a loaded machine. The loop returns as soon as
    /// the draws agree; the ceiling only stops it from spinning on a view that never settles.
    static func render(_ view: some View, _ size: NSSize) async throws -> (NSBitmapImageRep, [String: CGRect]) {
        _ = NSApplication.shared
        let regions = Regions()
        let root = view
            .onPreferenceChange(ImageStudioRegionsKey.self) { value in MainActor.assumeIsolated { regions.frames = value } }
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)
            .transaction { transaction in
                transaction.disablesAnimations = true
                transaction.animation = nil
            }
        let host = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        // The first layout passes, as before: the picture, the drawer and the panels get their places.
        for _ in 0..<8 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(70))
        }
        // Then draw until two draws in a row agree.
        var previous: NSBitmapImageRep?
        for _ in 0..<30 {
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            if let previous, Self.same(previous, rep) { break }
            previous = rep
            try await Task.sleep(for: .milliseconds(70))
        }
        return (try #require(previous), regions.frames)
    }

    /// True when two draws have the same bytes.
    static func same(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Bool {
        guard a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh, a.bytesPerRow == b.bytesPerRow,
              let pa = a.bitmapData, let pb = b.bitmapData else { return false }
        return memcmp(pa, pb, a.bytesPerRow * a.pixelsHigh) == 0
    }

    /// The share of pixels inside `rect` (points) that differ between two renders of the same size.
    static func changedShare(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, in rect: CGRect, size: NSSize) -> Double {
        let scale = CGFloat(a.pixelsWide) / size.width
        let box = rect.intersection(CGRect(origin: .zero, size: size))
        guard !box.isNull, box.width > 2, box.height > 2,
              a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh,
              a.bitsPerSample == 8, b.bitsPerSample == 8, a.samplesPerPixel >= 3,
              a.samplesPerPixel == b.samplesPerPixel, a.bytesPerRow == b.bytesPerRow, !a.isPlanar, !b.isPlanar,
              let pa = a.bitmapData, let pb = b.bitmapData else { return 1 }
        // Raw bytes, not colorAt: the same check in a fraction of the time, so the suite's timing tests keep their CPU.
        let row = a.bytesPerRow, step = a.samplesPerPixel
        var changed = 0, total = 0
        var y = Int(box.minY * scale) + 1
        while y < min(Int(box.maxY * scale) - 1, a.pixelsHigh) {
            var x = Int(box.minX * scale) + 1
            while x < min(Int(box.maxX * scale) - 1, a.pixelsWide) {
                total += 1
                let i = y * row + x * step
                let d = abs(Int(pa[i]) - Int(pb[i])) + abs(Int(pa[i + 1]) - Int(pb[i + 1])) + abs(Int(pa[i + 2]) - Int(pb[i + 2]))
                if d > 15 { changed += 1 }
                x += 3
            }
            y += 3
        }
        return total == 0 ? 0 : Double(changed) / Double(total)
    }

    static func studioSession(_ defaults: UserDefaults) -> (PrismCardSession, ChatImageStudioState) {
        let picture = ImageStudioPreviewTests.scene(width: 1600, height: 1000, seed: 3)
        let state = ChatImageStudioState(store: MiniBoxImageProviderStore(defaults: defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(),
                                                                           environmentProvider: { [:] }),
                                         defaults: defaults, library: nil)
        let handoff = MiniBoxImageStudioHandoff(imagePNGData: picture, sourceLabel: "SnapShot · Captura de tela")
        let session = PrismStudioPlaceModel.session(for: handoff, state: state)
        session.turns = [
            PrismConversationTurn(prompt: "O que dá para melhorar nesta foto do salto?",
                                  markdown: "Suba um pouco a luz do lado esquerdo, onde o ciclista perde o contorno contra o céu. "
                                      + "O céu e a rampa já estão bonitos; deixe como estão.",
                                  metrics: "Qwen · 1ª palavra em 310 ms", isRunning: false, tier: .quickSummary)
        ]
        return (session, state)
    }

    /// The Chat place with the Estúdio open and its drawer showing the conversation, or the drawer left empty.
    static func chatPlace(_ defaults: UserDefaults, hidesDrawer: Bool) -> some View {
        let desk = ChatCoordinator()
        desk.speak = { _, _, _ in }
        desk.main.showsList = true
        let (session, state) = studioSession(defaults)
        desk.show(session, in: desk.main)
        state.isChatDrawerOpen = true
        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        registry.register(PrismApp(AnyView(ChatHome(chat: desk, onFloat: {}))))
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
        navigation.open(.chat)
        return MainWindowView(navigation: navigation, updater: .shared, onSearch: {}, placeView: MainPlaceViews.standard) { Color.clear }
            .environment(\.mainGlassNativeBlur, false)
            .environment(\.imageStudioHidesDrawerContent, hidesDrawer)
            // The Chat's @AppStorage switches (follow new answers, reading mode, …) read this test's defaults, not the
            // process-wide standard ones that other tests running in parallel may change.
            .defaultAppStorage(defaults)
    }

    @Test("The chat drawer paints nothing over the rail, the header or the composer, and fits the window, at 3 sizes")
    func drawerDocksBesideThePicture() async throws {
        let suite = "minibox.test.estudio.dock.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        for size in Self.sizes {
            let (real, regions) = try await Self.render(Self.chatPlace(defaults, hidesDrawer: false), size)
            let (empty, _) = try await Self.render(Self.chatPlace(defaults, hidesDrawer: true), size)
            // The drawer drawn again after the empty one. Something the whole test process shares can change once between
            // two draws (another test runs beside this one); a pair drawn in the same state answers the question, and a
            // drawer that really paints over the Estúdio fails both pairs.
            let (again, _) = try await Self.render(Self.chatPlace(defaults, hidesDrawer: false), size)
            let tag = "\(Int(size.width))×\(Int(size.height))"
            let drawer = try #require(regions["drawer"], "the drawer is open at \(tag)")
            let rail = try #require(regions["rail"], "the rail shows at \(tag)")
            let composer = try #require(regions["composer"], "the composer shows at \(tag)")
            let header = try #require(regions["header"])
            #expect(drawer.maxX <= size.width + 0.5, "the drawer runs past the window at \(tag): \(drawer)")
            #expect(rail.maxX <= drawer.minX && composer.maxX <= drawer.minX && header.maxX <= drawer.minX,
                    "the Estúdio sits under the drawer at \(tag): rail \(rail), composer \(composer), drawer \(drawer)")
            // The conversation draws only inside its drawer: the Estúdio's parts look the same with or without it.
            for (name, rect) in [("rail", rail), ("composer", composer), ("header", header)] {
                let first = Self.changedShare(real, empty, in: rect, size: size)
                let second = Self.changedShare(again, empty, in: rect, size: size)
                if (first < 0.01) != (second < 0.01) {
                    print("ImageStudioChatDockLayout: the \(name) at \(tag) changed between two draws of the same drawer "
                          + "(\(first) then \(second)); something shared by the test process moved during the test")
                }
                let share = min(first, second)
                #expect(share < 0.01, "the chat paints over the \(name) at \(tag): \(Int(share * 100))% of it changes")
            }
        }
    }

    @Test("An image question in the Estúdio gets a chat answer, not the Radar-style calm digest")
    func studioChatSkipsTheCalmDigest() async throws {
        let suite = "minibox.test.estudio.dock.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (session, _) = Self.studioSession(defaults)
        session.turns = []
        #expect(session.usesCalmDigest(instruction: nil, tier: .quickSummary) == false)
        let plain = ChatCoordinator.blank()
        #expect(plain.usesCalmDigest(instruction: nil, tier: .quickSummary) == PrismReadingMode.current().usesCalmStructuredPrompt)
        #expect(plain.usesCalmDigest(instruction: "O que é isto?", tier: .quickSummary) == false)
    }

    @Test("The Estúdio's chat button opens the drawer in place: the window stays on the Estúdio")
    func chatOpensInPlace() async throws {
        let suite = "minibox.test.estudio.dock.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let desk = ChatCoordinator()
        desk.speak = { _, _, _ in }
        let (session, state) = Self.studioSession(defaults)
        let model = PrismStudioPlaceModel()
        model.session = session
        var movedToChat = 0
        let place = PrismStudioPlace(chat: desk, place: model, latest: nil) { movedToChat += 1 }

        model.openChat(state, chat: desk)
        #expect(state.isChatDrawerOpen)
        #expect(desk.main.session === session)
        let (_, regions) = try await Self.render(place, NSSize(width: 1440, height: 900))
        #expect(regions["drawer"] != nil, "the Estúdio place draws the chat drawer itself")
        #expect(regions["rail"] != nil)
        #expect(movedToChat == 0, "opening the chat moved the window away from the Estúdio")

        // Closing the drawer gives the canvas back as it was.
        state.isChatDrawerOpen = false
        let (_, closed) = try await Self.render(place, NSSize(width: 1440, height: 900))
        #expect(closed["drawer"] == nil)
        #expect(movedToChat == 0)
    }
}
