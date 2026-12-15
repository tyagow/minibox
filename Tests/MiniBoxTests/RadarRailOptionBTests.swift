import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// Rail option B (Tiago, 2026-12-15): the lenses leave the rail for one segmented control over the content, the Filtro
/// lens is gone, and the detached Radar shows one line per message. Invented cards only.
@MainActor @Suite(.serialized)
struct RadarRailOptionBTests {
    private struct Radar {
        let defaults: UserDefaults
        let store: TickerStore
        let config: TickerConfigStore
        let reader: TickerReader
        let floating: TickerHUDController
        let main: TickerHUDController
        let cleanup: () -> Void
    }

    private nonisolated static func answer(_ verdict: String, _ sentence: String) -> String {
        #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"inventado","falta":[],"fatos":[],"trecho":""}"#
    }

    private static func radar(layout: TickerRadarLayout? = nil) throws -> Radar {
        let suite = "minibox.test.rail-b.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        for place in [TickerRadarPlace.floating, .main] { layout?.save(place, to: defaults) }
        let reader = TickerReader(defaults: defaults) { _, prompt in
            prompt.contains("?") ? Self.answer("precisa", "Uma pergunta simples de teste.")
                : Self.answer("saber", "Uma novidade inventada para o teste.")
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.isHUDVisible = false
        let floating = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                           place: .floating, defaults: defaults, reader: reader)
        let main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)
        return Radar(defaults: defaults, store: store, config: config, reader: reader, floating: floating, main: main) {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: Lenses

    @Test("The lenses are Lista, Colunas, Foco, Novidades, Caminhos and Teatro: no Filtro")
    func lensListHasNoFiltro() {
        let modes: [TickerHUDPresentation] = [.list, .columns, .focus, .recap, .paths, .theater]
        #expect(TickerHUDPresentation.radarModes == modes)
        #expect(!TickerHUDPresentation.allCases.map(\.rawValue).contains("filter"))
        #expect(TickerHUDPresentation(agentName: "filtro") == .list)
        #expect(TickerHUDPresentation(agentName: "filter") == .list)
        #expect(TickerHUDCommand.parse("filtro", currentScale: 1)?.presentation == .list)
        #expect(TickerRadarHint.pick(layout: .init(), waitingAgents: 0, waiting: 0, filteredUrgent: 5)?.view == .list)
    }

    @Test("A saved Filtro lens opens on the Lista and keeps the rest of the saved layout")
    func savedFiltroLandsOnLista() throws {
        var saved = TickerRadarLayout()
        saved.listGrouping = .agent
        saved.recapMinutes = 30
        saved.sizes = ["list": CGSize(width: 512, height: 640)]
        var json = try #require(String(data: JSONEncoder().encode(saved), encoding: .utf8))
        json = json.replacingOccurrences(of: #""view":"list""#, with: #""view":"filter""#)
        #expect(json.contains(#""view":"filter""#))
        let decoded = try JSONDecoder().decode(TickerRadarLayout.self, from: Data(json.utf8))
        #expect(decoded.view == .list && decoded.listGrouping == .agent && decoded.recapMinutes == 30)
        #expect(decoded.sizes["list"] == CGSize(width: 512, height: 640))

        let radar = try Self.radar()
        defer { radar.cleanup() }
        for place in [TickerRadarPlace.floating, .main] {
            radar.defaults.set(Data(json.utf8), forKey: TickerRadarLayout.key(place))
        }
        for place in [TickerRadarPlace.floating, .main] {
            let host = TickerHUDController(store: radar.store, config: radar.config, urgency: .init(defaults: radar.defaults),
                                           place: place, defaults: radar.defaults, reader: radar.reader)
            #expect(host.layout.view == .list, "\(place) did not land on the Lista")
            #expect(host.layout.listGrouping == .agent, "\(place) lost the rest of its saved layout")
        }
    }

    @Test("The segment offers every lens with its name and number key, and each key opens that lens in both hosts")
    func segmentExposesEveryLens() async throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let lenses = TickerRadarChrome.lenses
        #expect(lenses.map(\.mode) == TickerHUDPresentation.radarModes)
        #expect(lenses.map(\.shortcut) == ["1", "2", "3", "4", "5", "6"])
        for lens in lenses {
            #expect(lens.name.hasPrefix(lens.mode.title + " · ") && lens.name.count > lens.mode.title.count + 3)
            // Teatro is never a saved view: its key stages a card (TheaterInWindowTests covers both hosts).
            guard lens.mode != .theater else { continue }
            for host in [radar.floating, radar.main] {
                #expect(host.presentView(key: lens.shortcut) && host.layout.view == lens.mode)
            }
        }
        // W16W: 6 stages a card in the main window's Teatro lens; the saved lens stays.
        radar.main.surfaceHost = TickerHostWindowBox()
        radar.store.post(text: "Decisão inventada?", source: "Agente de teste",
                         interaction: .init(actions: [.init(id: "sim", label: "Sim")]))
        #expect(radar.main.presentView(key: "6") && radar.main.shownLens == .theater)
        #expect(radar.main.layout.view == lenses[4].mode)
        #expect(!radar.floating.presentView(key: "7"))

        // The drawn segment carries each name to VoiceOver and the tooltip.
        radar.main.present(.list)
        let tree = try await Self.render(TickerSurfaceView(controller: radar.main), size: NSSize(width: 1100, height: 720))
        let labels = Set(tree.elements.map(\.label))
        for lens in lenses { #expect(labels.contains(lens.name), "The segment has no button named \(lens.name)") }
        #expect(!labels.contains { $0.hasPrefix("Filtro") })
    }

    // MARK: Detached one-line rows

    @Test("Only the detached Lista alone in its window uses one-line rows")
    func detachedUsesLineRows() {
        #expect(TickerRadarLayout.usesLineRows(place: .floating, view: .list, beside: false))
        #expect(!TickerRadarLayout.usesLineRows(place: .main, view: .list, beside: false))
        #expect(!TickerRadarLayout.usesLineRows(place: .floating, view: .list, beside: true))
        for view in TickerHUDPresentation.radarModes where view != .list {
            #expect(!TickerRadarLayout.usesLineRows(place: .floating, view: view, beside: false))
        }
    }

    @Test("At its first size the detached Radar shows at least 6 whole rows, at 1.0× and 1.44×, Equilibrado and XL")
    func detachedFitsSixRows() async throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let wait = TickerCardAction(id: "no", label: "Esperar")
        for index in 1...7 { radar.store.post(text: "Novidade inventada número \(index)", source: "Bot \(index)") }
        for index in 1...3 {
            radar.store.post(text: "Decidir a pergunta inventada \(index)?", source: "Agente \(index)",
                             interaction: .init(actions: [.init(id: "yes", label: "Aprovar", style: .primary), wait]))
        }
        for item in radar.store.activeItems { _ = await radar.reader.waitForReading(item, seconds: 60) }
        radar.floating.present(.list)
        for (text, density) in [(1.0, MiniBoxVisualDensity.balanced), (1.44, .balanced), (1.44, .xl)] {
            radar.config.displayScale.set(readingScale: text, density: density, persist: false)
            let size = TickerHUDController.firstFloatingSize(.list, text: CGFloat(text))
            let tree = try await Self.render(TickerSurfaceView(controller: radar.floating), size: size)
            let rows = tree.elements.filter { $0.identifier == "radar.line" }
            let visible = rows.filter { row in tree.scrollAreas.contains { $0.insetBy(dx: -0.5, dy: -0.5).contains(row.frame) } }
            #expect(visible.count >= 6, "\(text)× \(density.label) at \(size): \(visible.count) whole rows of \(rows.count)")
            #expect(rows.count >= 6)
        }
        radar.config.displayScale.set(readingScale: 1, density: .balanced, persist: false)
    }

    @Test("A one-line row opens its message in place with every answer, and going back shows the lines again")
    func openAndCloseLineRow() async throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let item = try #require(radar.store.post(text: "Publicar a versão inventada?", source: "Agente",
                                                 interaction: .init(actions: [.init(id: "yes", label: "Publicar", style: .primary),
                                                                              .init(id: "no", label: "Esperar")])))
        radar.store.post(text: "Novidade inventada", source: "Bot")
        for entry in radar.store.activeItems { _ = await radar.reader.waitForReading(entry, seconds: 60) }
        radar.floating.present(.list)
        let size = TickerHUDController.firstFloatingSize(.list, text: 1)
        let closed = try await Self.render(TickerSurfaceView(controller: radar.floating), size: size)
        #expect(closed.elements.filter { $0.identifier == "radar.line" }.count == 2)
        // The line offers one answer: the item's primary one.
        #expect(TickerRadarLineRow.answer(radar.floating.listAnswers(item))?.label == "Publicar")

        radar.floating.open(item)
        #expect(radar.floating.state.selectedItemID == item.id)
        let opened = try await Self.render(TickerSurfaceView(controller: radar.floating), size: size)
        let labels = opened.elements.map(\.label)
        #expect(opened.elements.allSatisfy { $0.identifier != "radar.line" }, "The open message must cover the lines")
        #expect(labels.contains("Voltar à lista"), "The open message has no way back: \(labels)")
        #expect(labels.contains { $0.contains("Publicar") } && labels.contains { $0.contains("Esperar") }, "Not every answer: \(labels)")

        radar.floating.closeDetail()
        #expect(radar.floating.state.selectedItemID == nil)
        let back = try await Self.render(TickerSurfaceView(controller: radar.floating), size: size)
        #expect(back.elements.filter { $0.identifier == "radar.line" }.count == 2)
    }

    @Test("An answer sent from a line stays in Precisa de você for the hold, then leaves")
    func lineRowInlineSendHolds() async throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let item = try #require(radar.store.post(text: "Aprovar a pergunta inventada?", source: "Agente",
                                                 interaction: .init(actions: [.init(id: "yes", label: "Aprovar", style: .primary),
                                                                              .init(id: "no", label: "Esperar")])))
        _ = await radar.reader.waitForReading(item, seconds: 60)
        let answer = try #require(TickerRadarLineRow.answer(radar.floating.listAnswers(item)))
        #expect(answer.kind == .send && answer.label == "Aprovar")
        #expect(radar.floating.answerInline(item, answer) == .pending)
        radar.floating.choiceUndo.fire(item.id)
        #expect(radar.floating.inlineSends[item.id] == .sent)
        #expect(radar.floating.listPlacement(item) == .needsYou)
        radar.floating.releaseInlineSend(item.id, after: .milliseconds(10))
        for _ in 0..<200 where radar.floating.inlineSends[item.id] != nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(radar.floating.inlineSends[item.id] == nil)
    }

    // MARK: Rendering

    private struct Tree {
        struct Element { let label: String; let identifier: String; let frame: CGRect }
        var elements: [Element] = []
        var scrollAreas: [CGRect] = []
    }

    /// Lays the view out in a window never put on screen and reads its accessibility tree: names, identifiers, frames.
    private static func render(_ view: some View, size: NSSize) async throws -> Tree {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.environment(\.miniboxShellNativeBlur, false)
            .frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        // SwiftUI builds its accessibility tree only for an assistive client; this is the switch a screen reader sets
        // (RenderedContrastAuditTests uses the same one).
        NSApp.perform(Selector(("accessibilitySetEnhancedUserInterfaceAttribute:")), with: NSNumber(value: true))
        for _ in 0..<8 {
            host.layoutSubtreeIfNeeded()
            _ = host.accessibilityChildren()
            try await Task.sleep(for: .milliseconds(80))
        }
        var tree = Tree()
        var visited = Set<ObjectIdentifier>()
        func text(_ object: AnyObject, _ name: String) -> String? {
            guard let object = object as? NSObject, object.responds(to: Selector(name)),
                  let value = object.perform(Selector(name))?.takeUnretainedValue() else { return nil }
            if let string = value as? NSString { return string as String }
            if let attributed = value as? NSAttributedString { return attributed.string }
            return nil
        }
        func walk(_ element: Any, depth: Int) {
            guard depth < 80 else { return }
            let object = element as AnyObject
            guard visited.insert(ObjectIdentifier(object)).inserted else { return }
            let frame = object.accessibilityFrame?() ?? .zero
            if (object.accessibilityRole?()).flatMap({ $0 }) == .scrollArea { tree.scrollAreas.append(frame) }
            let label = ["accessibilityLabel", "accessibilityTitle"].lazy.compactMap { text(object, $0) }.first { !$0.isEmpty } ?? ""
            let identifier = text(object, "accessibilityIdentifier") ?? ""
            if !label.isEmpty || !identifier.isEmpty { tree.elements.append(.init(label: label, identifier: identifier, frame: frame)) }
            for child in (object.accessibilityChildren?() ?? nil) ?? [] { walk(child, depth: depth + 1) }
        }
        walk(host, depth: 0)
        return tree
    }
}
