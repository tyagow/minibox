import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// W16P: the Foco heading is one line on the lens segment's line (W16S), a side card fades under the front card,
/// and a side card shows a waiting answer as one line without a Desfazer it cannot click.
@MainActor @Suite(.serialized)
struct RadarFocusHeaderTests {
    private nonisolated static func answer(_ verdict: String) -> String {
        #"{"veredito":"\#(verdict)","frase":"Frase inventada para o teste.","motivo":"inventado","falta":[],"fatos":[],"trecho":""}"#
    }

    private struct Fixture {
        let store: TickerStore
        let main: TickerHUDController
        let reader: TickerReader
    }

    private func fixture(_ body: @MainActor (Fixture) async throws -> Void) async throws {
        let suite = "minibox.test.focusheader.\(UUID())"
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

    @Test func deckTitleNamesWhatItHolds() async throws {
        try await fixture { f in
            let report = try #require(f.store.post(text: "Roteiro inventado pronto", category: "report"))
            _ = await f.reader.waitForReading(report, seconds: 30)
            f.main.present(.focus)
            #expect(f.main.focusOrder.title == "Vale saber" && !f.main.focusOrder.decides)
            let question = try #require(f.store.post(text: "Publicar a versão inventada?",
                                                     interaction: .init(actions: [.init(id: "y", label: "Publicar")])))
            _ = await f.reader.waitForReading(question, seconds: 30)
            #expect(f.main.focusOrder.title == "Precisa de você" && f.main.focusOrder.decides)
        }
    }

    @Test func sideCardFadeStartsUnderTheFrontCardAndFillsTheCard() {
        for (wing, exposed, size) in [(CGFloat(520), CGFloat(240), CGFloat(0.86)), (420, 160, 0.78), (300, 290, 0.86), (300, 300, 0.78)] {
            let fade = TickerFocusDeck.wingFade(wingWidth: wing, exposed: exposed, size: size)
            // On screen the readable part (exposed) stays solid; the fade lies under the front card.
            #expect(fade.solid * size >= exposed - 0.5)
            #expect(abs(fade.solid + fade.fade + fade.clear - wing / size) < 0.5)
            #expect(fade.fade >= 0 && fade.clear >= 0)
        }
    }

    /// W16S: the heading line is the lens band again, as in Mock D. The section name and the pager sit on the lens
    /// segment's line, level with it (W16P), left of it and never under it; the cards scroll below that line (W16R).
    @Test func headingSharesTheLensLineAtEverySize() async throws {
        try await fixture { f in
            for text in ["Publicar a versão inventada?", "Apagar a tabela inventada?", "Qual nome inventado fica?"] {
                let item = try #require(f.store.post(text: text, interaction: .init(actions: [.init(id: "y", label: "Sim")])))
                _ = await f.reader.waitForReading(item, seconds: 30)
            }
            f.main.present(.focus)
            let pagerLabel = "\(f.main.focusOrder.index + 1) de \(f.main.focusOrder.items.count)"
            for (size, scale) in [(NSSize(width: 1440, height: 900), 1.0), (NSSize(width: 1440, height: 900), 1.44),
                                  (NSSize(width: 1024, height: 700), 1.0), (NSSize(width: 1024, height: 700), 1.44)] {
                let metrics = MiniBoxScaleMetrics(text: scale, density: scale > 1.2 ? .xl : .balanced)
                let view = TickerSurfaceView(controller: f.main)
                    .frame(width: size.width, height: size.height)
                    .environment(\.miniboxScale, metrics).environment(\.colorScheme, .dark)
                let frames = try await Self.frames(of: ["Modos do Radar", "Precisa de você", pagerLabel], in: view, size: size)
                let label = "\(Int(size.width))×\(Int(size.height)) ×\(scale)"
                let lens = try #require(frames["Modos do Radar"], "No lens segment at \(label)")
                let heading = try #require(frames["Precisa de você"], "No heading at \(label)")
                let pager = try #require(frames[pagerLabel], "No pager at \(label)")
                for (name, frame) in [("heading", heading), ("pager", pager)] {
                    #expect(abs(lens.midY - frame.midY) <= 3, "\(name) \(frame) is off the lens line \(lens) at \(label)")
                    #expect(frame.maxX <= lens.minX, "the lens \(lens) covers the \(name) \(frame) at \(label)")
                }
                #expect(pager.minX > heading.maxX, "pager \(pager) not after the heading \(heading) at \(label)")
            }
            // Too narrow for one line: the pager may drop under the name, but the lenses never cover either.
            for size in [NSSize(width: 760, height: 600), NSSize(width: 640, height: 600)] {
                let metrics = MiniBoxScaleMetrics(text: 1.44, density: .xl)
                let view = TickerSurfaceView(controller: f.main)
                    .frame(width: size.width, height: size.height)
                    .environment(\.miniboxScale, metrics).environment(\.colorScheme, .dark)
                let frames = try await Self.frames(of: ["Modos do Radar", "Precisa de você", pagerLabel], in: view, size: size)
                let label = "\(Int(size.width))×\(Int(size.height)) ×1.44"
                let lens = try #require(frames["Modos do Radar"], "No lens segment at \(label)")
                for name in ["Precisa de você", pagerLabel] {
                    let frame = try #require(frames[name], "No \(name) at \(label)")
                    #expect(!frame.intersects(lens), "the lens \(lens) covers \(name) \(frame) at \(label)")
                }
            }
        }
    }

    @Test func sideCardShowsAWaitingAnswerWithoutDesfazer() async throws {
        try await fixture { f in
            let item = try #require(f.store.post(text: "Apagar a tabela inventada?",
                                                 interaction: .init(actions: [.init(id: "y", label: "Apagar", style: .primary)])))
            _ = await f.reader.waitForReading(item, seconds: 30)
            let send = try #require(f.main.listAnswers(item).first { $0.kind == .send })
            #expect(f.main.answerInline(item, send) == .pending)
            let palette = TickerHUDPalette(accent: TickerTheme.radar)
            let size = NSSize(width: 520, height: 420)
            @MainActor func labels(_ layout: TickerRadarRow.Layout) async throws -> [String: CGRect] {
                let row = TickerRadarRow(controller: f.main, palette: palette, item: item, layout: layout)
                    .frame(width: size.width).environment(\.colorScheme, .dark)
                return try await Self.frames(of: ["Desfazer", "Enviando “Apagar”…"], in: row, size: size)
            }
            let wing = try await labels(.wing)
            #expect(wing["Desfazer"] == nil)
            #expect(wing["Enviando “Apagar”…"] != nil)
            let front = try await labels(.front)
            #expect(front["Desfazer"] != nil)
        }
    }

    /// Accessibility frames, in the window's top-left coordinates, of the elements whose label is in `labels`.
    static func frames(of labels: Set<String>, in view: some View, size: NSSize) async throws -> [String: CGRect] {
        _ = NSApplication.shared
        NSApp.perform(Selector(("accessibilitySetEnhancedUserInterfaceAttribute:")), with: NSNumber(value: true))
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        for _ in 0..<8 {
            host.layoutSubtreeIfNeeded()
            _ = host.accessibilityChildren()
            try await Task.sleep(for: .milliseconds(80))
        }
        var found: [String: CGRect] = [:]
        var visited = Set<ObjectIdentifier>()
        func walk(_ element: Any, depth: Int) {
            guard depth < 80 else { return }
            let object = element as AnyObject
            guard visited.insert(ObjectIdentifier(object)).inserted else { return }
            let named = [(object as? NSObject)?.value(forKey: "accessibilityLabel") as? String,
                         (object as? NSObject)?.value(forKey: "accessibilityValue") as? String].compactMap { $0 }
            if let name = named.first(where: labels.contains),
               found[name] == nil, let screen = object.accessibilityFrame?(), screen.width > 0 {
                let inWindow = window.convertFromScreen(screen)
                found[name] = CGRect(x: inWindow.minX, y: host.bounds.height - inWindow.maxY, width: inWindow.width, height: inWindow.height)
            }
            for child in (object.accessibilityChildren?() ?? nil) ?? [] { walk(child, depth: depth + 1) }
        }
        walk(host, depth: 0)
        return found
    }
}
