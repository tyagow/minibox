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
        // W16W: Teatro is the last lens. Its key stages a card: in the main window's own Teatro lens, and from the
        // detached Radar in the Teatro window, which this test never opens.
        for key in 1...8 where TickerLensKeys.lens(key: String(key), modifiers: [], typing: false) != .theater {
            if floating.presentView(key: String(key)) { floatingModes.append(floating.layout.view) }
            if main.presentView(key: String(key)) { mainModes.append(main.layout.view) }
        }
        #expect(floatingModes == mainModes)
        let saved = TickerHUDPresentation.radarModes.filter { $0 != .theater }
        #expect(mainModes == saved)
        #expect(TickerHUDPresentation.radarModes.last == .theater)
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

    @Test("Foco holds a report the private AI is still reading, so a card never flashes and vanishes")
    func focusHoldsReportsBeingRead() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("minibox.test.focus.\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = TickerStore(storageURL: url)
        let read = try #require(store.post(text: "Relatório inventado já lido", source: "Teste"))
        let fresh = try #require(store.post(text: "Relatório inventado chegando", source: "Teste"))
        let ask = try #require(store.post(text: "Decisão inventada chegando?", source: "Teste",
                                          interaction: .init(actions: [.init(id: "ok", label: "OK")])))
        let reports = TickerFocusOrder([read, fresh], selection: nil, placement: { _ in .goodToKnow },
                                       beingRead: { $0.id == fresh.id })
        #expect(reports.items.map(\.id) == [read.id])
        // A question is never held: it may need an answer now.
        let decisions = TickerFocusOrder([ask, read, fresh], selection: nil,
                                         placement: { $0.hasPendingInteraction ? .needsYou : .goodToKnow },
                                         beingRead: { _ in true })
        #expect(decisions.items.map(\.id) == [ask.id] && decisions.news.isEmpty)
        // Once read, the report shows as before.
        let after = TickerFocusOrder([read, fresh], selection: nil, placement: { _ in .goodToKnow })
        #expect(Set(after.items.map(\.id)) == [read.id, fresh.id])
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
