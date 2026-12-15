import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// W16Q: one section rule for Lista and Foco, a quiet undo bar, and the scroll edges that fade.
@MainActor @Suite(.serialized)
struct RadarW16QTests {
    private nonisolated static func answer(_ verdict: String) -> String {
        #"{"veredito":"\#(verdict)","frase":"Frase inventada para o teste.","motivo":"inventado","falta":[],"fatos":[],"trecho":""}"#
    }

    private struct Fixture {
        let store: TickerStore
        let main: TickerHUDController
        let reader: TickerReader
    }

    private func fixture(_ body: (Fixture) async throws -> Void) async throws {
        let suite = "minibox.test.w16q.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let reader = TickerReader(defaults: defaults) { _, prompt in Self.answer(prompt.contains("?") ? "precisa" : "saber") }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.isHUDVisible = false
        let main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)
        main.choiceUndo.sleep = { _ in try? await Task.sleep(for: .seconds(3600)) }
        try await body(Fixture(store: store, main: main, reader: reader))
    }

    // MARK: - Gap 14: one section rule

    @Test func sectionRuleNamesEveryKindOnce() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("minibox.test.w16q.\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = TickerStore(storageURL: url)
        let requested = try #require(store.post(text: "Relatório pedido inventado", source: "Agente de teste", messageType: "report"))
        let plain = try #require(store.post(text: "Relatório inventado", source: "Agente de teste", category: "report"))
        let asked = try #require(store.post(text: "Pedido inventado com pergunta?", source: "Agente de teste", messageType: "requested",
                                            interaction: .init(actions: [.init(id: "y", label: "Sim")])))
        #expect(TickerRadarSection.of(requested, placement: .goodToKnow) == .requests)
        #expect(TickerRadarSection.of(plain, placement: .goodToKnow) == .goodToKnow)
        #expect(TickerRadarSection.of(plain, placement: .filtered) == .filtered)
        // A question waits for the user, also when the user asked for it.
        #expect(TickerRadarSection.of(asked, placement: .needsYou) == .needsYou)
        #expect(TickerRadarSection.requests.title == "Pedidos por você")
        #expect(TickerRadarSection.goodToKnow.title == "Vale saber")
        #expect(TickerRadarSection.needsYou.title == "Precisa de você")
    }

    /// The same requested report sits under "Pedidos por você" in Lista and in Foco.
    @Test func requestedReportHasOneSectionInListaAndFoco() async throws {
        try await fixture { f in
            let requested = try #require(f.store.post(text: "Relatório pedido inventado", source: "Agente de teste",
                                                      messageType: "report"))
            let report = try #require(f.store.post(text: "Roteiro inventado pronto", source: "Agente de teste", category: "report"))
            // Under a loaded machine a reading can take seconds; a report still being read waits off the Foco.
            for item in [requested, report] {
                let reading = await f.reader.waitForReading(item, seconds: 30)
                try #require(reading != nil)
            }

            f.main.present(.list)
            let lista = f.main.feedRows(f.main.displayItems).groups
            #expect(lista.first { $0.items.contains { $0.id == requested.id } }?.title == "Pedidos por você")
            #expect(lista.first { $0.items.contains { $0.id == report.id } }?.title == "Vale saber")

            // Without a question the requests lead the deck, and the reports wait below.
            f.main.present(.focus)
            var foco = f.main.focusOrder
            #expect(foco.title == "Pedidos por você" && foco.items.map(\.id) == [requested.id])
            #expect(foco.shelves.map(\.section) == [.goodToKnow] && foco.news.map(\.id) == [report.id])

            // With a question the deck asks, and the requested report keeps its section on the shelf below.
            let question = try #require(f.store.post(text: "Publicar a versão inventada?", source: "Agente de teste",
                                                     interaction: .init(actions: [.init(id: "y", label: "Publicar")])))
            let read = await f.reader.waitForReading(question, seconds: 30)
            try #require(read != nil)
            foco = f.main.focusOrder
            #expect(foco.title == "Precisa de você" && foco.items.map(\.id) == [question.id])
            #expect(foco.shelves.map(\.section) == [.requests, .goodToKnow])
            #expect(foco.shelves.first { $0.items.contains { $0.id == requested.id } }?.section.title == "Pedidos por você")

            f.main.present(.list)
            let again = f.main.feedRows(f.main.displayItems).groups
            #expect(again.map(\.title) == ["Precisa de você", "Pedidos por você", "Vale saber"])
        }
    }

    @Test func focusOrderOfPlainReportsIsUnchanged() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("minibox.test.w16q.\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = TickerStore(storageURL: url)
        let a = try #require(store.post(text: "Relatório inventado A", source: "Agente de teste", category: "report"))
        let b = try #require(store.post(text: "Relatório inventado B", source: "Agente de teste", category: "report"))
        let order = TickerFocusOrder([a, b], selection: nil, placement: { _ in .goodToKnow })
        #expect(order.title == "Vale saber" && order.items.map(\.id) == [a.id, b.id] && order.shelves.isEmpty)
    }

    // MARK: - Gap 4: the quiet undo bar

    @Test func undoBarStyleIsQuiet() {
        #expect(!TickerUndoBarStyle.undoIsFilled)
        #expect(!TickerUndoBarStyle.hasRim)
        #expect(TickerUndoBarStyle.progressHeight <= 2)
        #expect(TickerUndoBarStyle.undoTargetHeight >= 28)
        #expect(TickerUndoBarStyle.fillOpacity <= 0.06)
        #expect(TickerUndoBarStyle.countdown(3.2) == "envia em 4 s")
        #expect(TickerUndoBarStyle.countdown(0) == "enviando")
    }

    /// Drawn on the Radar's navy: no vermilion pixel (the old filled Desfazer) and no line at either end of the bar.
    @Test func undoBarDrawsNoRedButtonAndNoEdgeLines() throws {
        let navy = NSColor(srgbRed: 0.10, green: 0.14, blue: 0.26, alpha: 1)
        let choice = TickerPendingChoice(itemID: UUID(), actionID: "y", label: "Apagar", variantID: nil, variantLetter: nil,
                                         previousVariantID: nil, startedAt: Date(), duration: TickerChoiceUndo.window)
        for large in [false, true] {
            let bar = TickerUndoChoiceBar(choice: choice, large: large) {}
                .frame(width: 420).padding(20).background(Color(nsColor: navy))
                .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: bar)
            renderer.scale = 2
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            var red = 0
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                    guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    if c.redComponent > 0.6 && c.greenComponent < 0.4 && c.blueComponent < 0.35 { red += 1 }
                }
            }
            #expect(red == 0, "Desfazer must not be a filled red button")
            // Outside the bar: nothing. At its first and last 2 pt: nothing brighter than its own faint fill 4 pt in.
            let margin = 40
            func brightest(_ x: Int) -> Double {
                var value = -1.0
                for y in margin..<(bitmap.pixelsHigh - margin) {
                    guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    value = max(value, c.redComponent)
                }
                return value
            }
            // The navy as drawn (the renderer's color conversion moves it a little), and the bar's fill.
            let background = brightest(2)
            let fill = brightest(margin + 8)
            for x in [margin - 6, bitmap.pixelsWide - margin + 5] {
                #expect(brightest(x) <= background + 0.01, "Something drawn outside the bar (x = \(x)): \(brightest(x))")
            }
            for x in [margin, margin + 2, bitmap.pixelsWide - margin - 3] {
                #expect(brightest(x) <= fill + 0.02, "A line at the edge of the bar (x = \(x)): \(brightest(x)) vs fill \(fill)")
            }
        }
    }

    // MARK: - Gap 5: the scroll edges fade

    @Test func scrollEdgesFadeOnlyWhereTextContinues() {
        let rest = TickerRadarFadeEdges.at(offset: 0, visible: 500, content: 900)
        #expect(!rest.top && rest.bottom)
        let middle = TickerRadarFadeEdges.at(offset: 150, visible: 500, content: 900)
        #expect(middle.top && middle.bottom)
        let end = TickerRadarFadeEdges.at(offset: 400, visible: 500, content: 900)
        #expect(end.top && !end.bottom)
        let short = TickerRadarFadeEdges.at(offset: 0, visible: 500, content: 300)
        #expect(!short.top && !short.bottom)
        #expect(TickerRadarFadeEdges.length == 24)
    }
}
