import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// The detached Radar is the compact form of the main-window Radar: the same modes in the same order,
/// the same number keys and the same empty-state text.
@MainActor
@Suite("Radar twins")
struct RadarTwinContractTests {
    private func hosts() throws -> (floating: TickerHUDController, main: TickerHUDController, cleanup: () -> Void) {
        let suite = "minibox.test.twin-contract.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        let reader = TickerReader()
        let floating = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                           place: .floating, defaults: defaults, reader: reader)
        let main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)
        return (floating, main, {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        })
    }

    @Test("Both hosts open the same mode for each number key, in the same order")
    func sameModesSameKeys() throws {
        let (floating, main, cleanup) = try hosts()
        defer { cleanup() }
        var floatingModes: [TickerHUDPresentation] = [], mainModes: [TickerHUDPresentation] = []
        for key in 1...8 {
            if floating.presentView(key: String(key)) { floatingModes.append(floating.layout.view) }
            if main.presentView(key: String(key)) { mainModes.append(main.layout.view) }
        }
        #expect(floatingModes == mainModes)
        #expect(mainModes == TickerHUDPresentation.radarModes)
        #expect(mainModes.first == .list)
        #expect(!mainModes.contains(.bar), "Barra is the collapsed window, reached with its own button, not a mode")
    }

    @Test("Every Radar view says the same thing when there is nothing to show")
    func oneEmptyText() throws {
        #expect(TickerRadarChrome.emptyTitle(filtered: false) == "Nada novo")
        #expect(TickerRadarChrome.emptyTitle(filtered: true) == "Nada com este filtro")
        // No Radar view writes its own empty-state text: they all ask TickerRadarChrome.
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/TickerTool")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        var literals: [String] = []
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for line in source.split(separator: "\n") where line.contains("TickerRadarEmpty(title: \"") {
                literals.append(file.lastPathComponent + ": " + line.trimmingCharacters(in: .whitespaces))
            }
        }
        #expect(literals.isEmpty, "Empty-state text written inline: \(literals)")
    }

    @Test("Foco shows a side card only with room to read it, never an empty edge")
    func narrowFocusHasNoGhostCard() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("minibox.test.focus.\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = TickerStore(storageURL: url)
        for title in ["Primeira decisão inventada?", "Segunda decisão inventada?", "Terceira decisão inventada?"] {
            store.post(text: title, source: "Teste")
        }
        let order = TickerFocusOrder(store.activeItems, selection: nil, placement: { _ in .needsYou })
        #expect(order.layers.count == 3)
        // Detached 480 pt and 360 pt windows leave about 392 pt and 272 pt for the deck.
        #expect(TickerFocusDeck.shownLayers(order, width: 392, text: 1).count == 1)
        #expect(TickerFocusDeck.shownLayers(order, width: 272, text: 1).count == 1)
        // The main window at 820 pt and the detached window at 720 pt leave about 716 pt and 632 pt: no room to read a side card.
        #expect(TickerFocusDeck.shownLayers(order, width: 716, text: 1).count == 1)
        #expect(TickerFocusDeck.shownLayers(order, width: 632, text: 1).count == 1)
        #expect(TickerFocusDeck.shownLayers(order, width: 1036, text: 1).count == 3)
        #expect(TickerFocusDeck.shownLayers(order, width: 392, text: 1).first?.id == order.item(at: 0)?.id)
    }
}
