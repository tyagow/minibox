import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// W16Z: the Teatro says who sent the item and about what, starts on the 60-word brief, shows the change after
/// Arquivar or OK, and its stage has no tall empty region. Invented items only (W16ZFixtures).
@MainActor @Suite(.serialized)
struct W16ZTeatroTests {
    @MainActor final class Probe {
        var frames: [String: CGRect] = [:]
    }

    private static func controller() throws -> (TickerHUDController, String) {
        let suite = "minibox.test.w16z.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let reader = TickerReader(cacheURL: FileManager.default.temporaryDirectory.appendingPathComponent(suite + "-reader.json"),
                                  infer: { _, _ in "" })
        let hud = TickerHUDController(store: TickerStore(storageURL: url), config: .init(defaults: defaults),
                                      urgency: .init(defaults: defaults), defaults: defaults, reader: reader)
        return (hud, suite)
    }

    private static func cleanUp(_ suite: String) {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json"))
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(suite + "-reader.json"))
    }

    // MARK: Origin

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private static func item(source: String, origin: TickerReplyOrigin?, minutesAgo: Double) -> TickerItem {
        var item = TickerItem(text: "Relatório semanal da horta", fullContent: W16ZFixtures.longReport, source: source)
        item.origin = origin
        item.updatedAt = now.addingTimeInterval(-minutesAgo * 60)
        return item
    }

    @Test func originLineForThreeShapes() {
        let full = TickerTheaterOpening.make(for: Self.item(source: "Agente Exemplo · Projeto Horta", origin: W16ZFixtures.origin, minutesAgo: 12),
                                             reading: nil, digest: nil, now: Self.now)
        #expect(full.origin.text == "Agente Exemplo · T3 Code · Projeto Horta · há 12 min")
        #expect(full.barText == "Teatro · Agente Exemplo · T3 Code · Projeto Horta · há 12 min")
        #expect(full.windowTitle == "Teatro · Agente Exemplo · T3 Code · Projeto Horta")

        let noProject = TickerTheaterOpening.make(for: Self.item(source: "Agente Exemplo", origin: nil, minutesAgo: 3),
                                                  reading: nil, digest: nil, now: Self.now)
        #expect(noProject.origin.text == "Agente Exemplo · há 3 min")
        #expect(noProject.barText == "Teatro · Agente Exemplo · há 3 min")

        let nothing = TickerTheaterOpening.make(for: Self.item(source: "board", origin: nil, minutesAgo: 0),
                                                reading: nil, digest: nil, now: Self.now)
        #expect(nothing.origin.text == "Origem desconhecida · agora")
        #expect(nothing.windowTitle == "Teatro · Origem desconhecida")
        let window = TickerTheaterWindowController.title(for: Self.item(source: "board", origin: nil, minutesAgo: 0))
        #expect(window == "Teatro · Origem desconhecida")
    }

    /// Each shape puts its origin line on the stage, in the top bar and above the title, before the brief.
    @Test func originIsOnStageForThreeShapes() async throws {
        let (hud, suite) = try Self.controller()
        defer { Self.cleanUp(suite) }
        let shapes: [(String, TickerReplyOrigin?)] = [("Agente Exemplo · Projeto Horta", W16ZFixtures.origin),
                                                      ("Agente Exemplo", nil), ("board", nil)]
        for (source, origin) in shapes {
            var item = try #require(hud.store.post(text: "Relatório da horta de \(source)", fullContent: W16ZFixtures.longReport,
                                                   source: source, messageType: "report"))
            item.origin = origin
            hud.store.restore(item)
            let frames = try await Self.stageFrames(hud, item.id, size: NSSize(width: 1320, height: 860))
            let bar = try #require(frames[TheaterLayer.barOrigin], "\(source): no origin in the top bar")
            let header = try #require(frames[TheaterLayer.origin], "\(source): no origin on the stage")
            let brief = try #require(frames[TheaterLayer.brief], "\(source): no brief on the stage")
            #expect(bar.width > 40 && header.width > 40, "\(source): \(bar) \(header)")
            #expect(header.maxY <= brief.minY + 1, "\(source): origin \(header) not above the brief \(brief)")
        }
    }

    // MARK: Brief first

    @Test func briefComesFirstAndStaysShortForALongReport() async throws {
        let words = TickerReadingBrief.words(W16ZFixtures.longReport)
        #expect(words >= 1_900, "the invented report has \(words) words")
        let item = Self.item(source: "Agente Exemplo · Projeto Horta", origin: W16ZFixtures.origin, minutesAgo: 12)
        let opening = TickerTheaterOpening.make(for: item, reading: nil, digest: nil, now: Self.now)
        #expect(opening.brief.wordCount <= TickerReadingBrief.wordLimit, "brief has \(opening.brief.wordCount) words")
        #expect(!opening.brief.happened.isEmpty)
        #expect(opening.brief.needs == TickerReadingBrief.nothingToDo)
        #expect(opening.brief.context.contains("Projeto: Projeto Horta"))

        let (hud, suite) = try Self.controller()
        defer { Self.cleanUp(suite) }
        try W16ZFixtures.post(hud.store)
        let report = try W16ZFixtures.item(W16ZFixtures.reportTitle, in: hud.store)
        let frames = try await Self.stageFrames(hud, report.id, size: NSSize(width: 1320, height: 860))
        let brief = try #require(frames[TheaterLayer.brief])
        let answer = try #require(frames[TheaterLayer.answer])
        #expect(brief.maxY <= answer.minY + 1, "brief \(brief) is not above the first question's answer \(answer)")
    }

    // MARK: Arquivar and OK

    @Test func archiveInTheTeatroShowsTheNextAndEndsOnTudoLido() throws {
        let (hud, suite) = try Self.controller()
        defer { Self.cleanUp(suite) }
        try W16ZFixtures.post(hud.store)
        let report = try W16ZFixtures.item(W16ZFixtures.reportTitle, in: hud.store)
        let navigator = TickerTheaterNavigator(itemID: report.id)
        navigator.handoffDuration = 60

        let next = try #require(hud.theaterArchive(report, navigator: navigator))
        let map = hud.theaterMap(current: next)
        let position = try #require(map.firstIndex { $0.id == next }) + 1
        let agent = try #require(hud.store.items.first { $0.id == next }.flatMap { TickerCardOrigin.originLine(for: $0).who })
        let expected = "Próximo · \(position) de \(map.count) · de \(agent)"
        #expect(navigator.itemID == next)
        #expect(navigator.handoff?.label == expected)
        #expect(navigator.handoff?.arrivalID == next)
        #expect(!hud.store.items.contains { $0.id == report.id })

        // ⌘Z: the item comes back on stage and the label leaves.
        let undone = hud.theaterUndo(navigator: navigator)
        #expect(undone)
        #expect(navigator.itemID == report.id)
        #expect(navigator.handoff == nil)
        #expect(hud.store.items.contains { $0.id == report.id })

        // Archive everything: the stage says "Tudo lido" and stays; ⌘Z still works from there.
        var guardCount = 0
        while let current = hud.store.items.first(where: { $0.id == navigator.itemID }), guardCount < 10 {
            hud.theaterArchive(current, navigator: navigator)
            guardCount += 1
        }
        #expect(hud.store.items.isEmpty)
        #expect(navigator.isAllRead)
        #expect(navigator.handoff?.label == "Tudo lido")
        let back = hud.theaterUndo(navigator: navigator)
        #expect(back)
        #expect(!navigator.isAllRead)
        #expect(hud.store.items.contains { $0.id == navigator.itemID })
    }

    @Test func okInTheTeatroShowsTheSameLabelAndItLeaves() async throws {
        let (hud, suite) = try Self.controller()
        defer { Self.cleanUp(suite) }
        try W16ZFixtures.post(hud.store)
        let map = hud.theaterMap(current: nil)
        let first = try #require(map.first { $0.status == .report })
        let item = try #require(hud.store.items.first { $0.id == first.id })
        let navigator = TickerTheaterNavigator(itemID: item.id)
        navigator.handoffDuration = 0.05
        let next = try #require(hud.theaterOK(item, navigator: navigator))
        let label = try #require(navigator.handoff?.label)
        #expect(label.hasPrefix("Próximo · "), "\(label)")
        #expect(navigator.handoff?.arrivalID == next)
        try await Task.sleep(for: .milliseconds(400))
        #expect(navigator.handoff == nil, "the label stays after its time")
    }

    @Test func choosingAnotherItemClearsTheLabel() throws {
        let navigator = TickerTheaterNavigator(itemID: UUID())
        navigator.handoffDuration = 60
        let arrived = UUID()
        navigator.select(arrived)
        navigator.note(.next(id: arrived, position: 2, total: 3, agent: "Agente Exemplo"))
        navigator.select(UUID())
        #expect(navigator.handoff == nil)
    }

    @Test func shortWideStagesSetBriefAndQuestionSideBySide() {
        #expect(TheaterStageArrangement.choose(width: 900, height: 600, text: 1) == .stacked)
        #expect(TheaterStageArrangement.choose(width: 860, height: 420, text: 1.44) == .sideBySide)
        #expect(TheaterStageArrangement.choose(width: 600, height: 420, text: 1.44) == .stacked)
        #expect(DirectorText.addsToAnswer(caption: "“Este relatório não pede nada a você.”", answer: "Este relatório não pede nada a você.") == false)
        #expect(DirectorText.addsToAnswer(caption: "A bomba liga às 5h.", answer: "Nada pedido.") == true)
    }

    // MARK: Layout

    private static let cases: [(NSSize, Double)] = [(NSSize(width: 1440, height: 900), 1.0), (NSSize(width: 1440, height: 900), 1.44),
                                                    (NSSize(width: 1024, height: 700), 1.0), (NSSize(width: 1024, height: 700), 1.44)]

    /// The Teatro lens in the Veto window: no region of the stage card taller than 25% of it is empty, and the
    /// question card shows at least one line of its answer above the fold.
    @Test func theStageHasNoTallEmptyRegionAndShowsTheAnswer() async throws {
        let rig = try await RadarW16RRig.make(posts: { try W16ZFixtures.post($0) }, answers: W16ZFixtures.reading)
        defer { rig.tearDown() }
        rig.main.theaterOwner = rig.floating
        let report = try W16ZFixtures.item(W16ZFixtures.reportTitle, in: rig.store)
        var problems: [String] = []
        for (size, text) in Self.cases {
            rig.setText(text)
            rig.main.present(.focus)
            rig.main.showTheaterLens(report)
            let label = "\(Int(size.width))×\(Int(size.height)) ×\(text)"
            let probe = Probe()
            let (window, host) = try await rig.host(size: size, wrap: { view in
                AnyView(view.onPreferenceChange(TheaterLayerFrames.self) { frames in
                    MainActor.assumeIsolated { probe.frames = frames }
                })
            })
            let rep = try RadarW16RRig.bitmap(host, size: size)
            window.contentView = nil
            window.close()
            rig.main.leaveTheaterLens()
            guard let stage = probe.frames[TheaterLayer.stage] else { problems.append("\(label): no stage"); continue }
            let run = Self.longestEmptyRun(rep, in: stage)
            let limit = stage.height * 0.25
            if run > limit { problems.append("\(label): \(Int(run)) pt empty in a \(Int(stage.height)) pt stage (limit \(Int(limit)))") }
            guard let answer = probe.frames[TheaterLayer.answer] else { problems.append("\(label): no answer on stage"); continue }
            var bottom = stage.maxY
            if let footer = probe.frames[TheaterLayer.stageFooter], footer.minY > answer.minY { bottom = min(bottom, footer.minY) }
            let line = 22 * CGFloat(text)
            if answer.minY + line > bottom { problems.append("\(label): the answer \(answer) starts below the fold \(bottom)") }
        }
        #expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
    }

    /// The tallest band of pixel rows inside `rect` (window points) where every sampled pixel has the row's colour:
    /// no text, no line, no card edge. In points.
    static func longestEmptyRun(_ rep: NSBitmapImageRep, in rect: CGRect) -> CGFloat {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        let inset: CGFloat = 24
        let x0 = Int((rect.minX + inset) * scale), x1 = Int((rect.maxX - inset) * scale)
        let y0 = Int((rect.minY + inset) * scale), y1 = Int((rect.maxY - inset) * scale)
        guard x1 > x0, y1 > y0 else { return 0 }
        var longest = 0, run = 0
        for y in stride(from: y0, to: y1, by: 1) {
            var low: CGFloat = 1, high: CGFloat = 0
            for x in stride(from: x0, to: x1, by: 3) {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let luma = 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
                low = min(low, luma)
                high = max(high, luma)
            }
            if high - low < 0.04 { run += 1; longest = max(longest, run) } else { run = 0 }
        }
        return CGFloat(longest) / scale
    }

    /// The Teatro window's stage for `id`, laid out at `size`, and the frames of its named parts.
    static func stageFrames(_ hud: TickerHUDController, _ id: UUID, size: NSSize) async throws -> [String: CGRect] {
        _ = NSApplication.shared
        let probe = Probe()
        let view = TickerTheaterStageView(itemID: id, controller: hud, onToggleNativeFullScreen: {}, onClose: {})
            .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1))
            .environment(\.colorScheme, .dark)
            .environment(\.miniboxShellNativeBlur, false)
            .frame(width: size.width, height: size.height)
            .onPreferenceChange(TheaterLayerFrames.self) { frames in
                MainActor.assumeIsolated { probe.frames = frames }
            }
        let host = NSHostingView(rootView: AnyView(view))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        for _ in 0..<10 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
        }
        return probe.frames
    }
}
