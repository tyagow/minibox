import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCatalog
@testable import MiniBoxCore
@testable import PrismTool
@testable import TickerTool

@MainActor
@Suite("Center: one dot, direct actions")
struct CenterTests {
    private static func defaults() -> UserDefaults { UserDefaults(suiteName: "minibox.center.test.\(UUID().uuidString)")! }

    private static func registry(_ defaults: UserDefaults) -> MiniAppRegistry {
        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        MiniBoxCatalog.registerAll(into: registry)
        return registry
    }

    @Test("Each direct action has its own global shortcut, and ⌘⇧E is the empty chat")
    func directShortcuts() {
        let registry = Self.registry(Self.defaults())
        let found = Dictionary(uniqueKeysWithValues: MiniBoxCatalog.centerActions(in: registry).map { ($0.id, $0.shortcut) })
        #expect(found["prism"] == "⇧⌘E")
        #expect(found[PrismMiniApp.anonymousActionID] == "⌥⇧A")
        #expect(found[PrismMiniApp.diagramActionID] == "⌥⇧D")
        #expect(found[PrismMiniApp.voiceChatActionID] == "⌥⇧V")
        #expect(found[PrismMiniApp.selectionActionID] == "⌥⇧E")
        #expect(Set(found.values).count == found.count)
    }

    @Test("Letters are unique, and an app that is off leaves the center")
    func lettersAndDisabledApps() {
        let registry = Self.registry(Self.defaults())
        let all = MiniBoxCatalog.centerActions(in: registry)
        #expect(Set(all.map(\.key)).count == all.count)
        registry.setEnabled(false, for: "prism")
        #expect(MiniBoxCatalog.centerActions(in: registry).map(\.id) == ["ticker", "snapshot"])
    }

    @Test("The dot opens the Estúdio and the Replay, with their own letters, only when their apps are on")
    @MainActor
    func placesInTheDot() {
        let registry = Self.registry(Self.defaults())
        var opened: [String] = []
        let all = MiniBoxCatalog.centerActions(in: registry) { opened.append($0) }
        let ids = all.map(\.id)
        #expect(ids.suffix(2) == [MiniBoxCatalog.studioPlaceID, MiniBoxCatalog.replayPlaceID])
        #expect(Set(all.map(\.key)).count == all.count)
        all.first { $0.id == MiniBoxCatalog.studioPlaceID }?.perform()
        all.first { $0.id == MiniBoxCatalog.replayPlaceID }?.perform()
        #expect(opened == ["studio", "replay"])
        #expect(opened.allSatisfy { MainPlace(rawValue: $0) != nil })
        registry.setEnabled(false, for: "snapshot")
        #expect(!MiniBoxCatalog.centerActions(in: registry) { _ in }.map(\.id).contains(MiniBoxCatalog.replayPlaceID))
        #expect(MiniBoxCatalog.centerActions(in: registry).map(\.id).allSatisfy { !$0.hasPrefix("place.") })
    }

    private static let screen = CGRect(x: 100, y: 50, width: 1600, height: 1000)

    private static func layout(_ x: CGFloat, _ y: CGFloat, count: Int = 7, lead: Int = 1) -> MiniBoxCenterLayout {
        let room = screen.insetBy(dx: MiniBoxCenterLayout.inset(1.25), dy: MiniBoxCenterLayout.inset(1.25))
        let dot = CGPoint(x: room.minX + room.width * x, y: room.minY + room.height * y)
        return MiniBoxCenterLayout(count: count, lead: lead, dot: dot, area: screen, scale: 1.25)
    }

    @Test("The place of the dot decides the form")
    func formFollowsPlace() {
        #expect(Self.layout(0.5, 0.5).form == .ring)
        #expect(Self.layout(0.5, 0).form == .row)
        #expect(Self.layout(0.5, 1).form == .row)
        #expect(Self.layout(0, 0.5).form == .column)
        #expect(Self.layout(1, 0.5).form == .column)
        #expect(Self.layout(0, 0).form == .fan)
        #expect(Self.layout(1, 1).form == .fan)
    }

    @Test("Every icon stays on the screen, apart from the others and easy to point at, wherever the dot is",
          arguments: [3, 7, 10], [0, 0.1, 0.22, 0.5, 0.8, 1] as [CGFloat])
    func staysOnScreen(count: Int, x: CGFloat) {
        for y in stride(from: CGFloat(0), through: 1, by: 0.05) {
            let layout = Self.layout(x, y, count: count, lead: count == 10 ? 3 : 1)
            for index in 0..<count {
                let point = layout.slots[index].point
                let circle = CGRect(x: point.x - layout.radius, y: point.y - layout.radius, width: layout.radius * 2, height: layout.radius * 2)
                #expect(Self.screen.contains(circle), "\(layout.form) \(x) \(y) \(index)")
                #expect(layout.action(at: point) == index)
                for other in 0..<index {
                    let next = layout.slots[other].point
                    let gap = hypot(next.x - point.x, next.y - point.y)
                    #expect(gap >= layout.radius * 2.2, "\(layout.form) \(x) \(y) \(index) \(other)")
                }
            }
            #expect(layout.action(at: layout.dot) == nil)
        }
    }

    private static func run(_ motion: inout MiniBoxCenterMotion, _ seconds: Double, _ layout: MiniBoxCenterLayout, hot: Int? = nil,
                            pointer: CGPoint? = nil, isOpen: Bool = true, showsNames: Bool = true) -> (largest: CGFloat, isMoving: Bool) {
        var largest: CGFloat = 0, isMoving = true
        for _ in 0..<Int(seconds * 120) {
            let before = motion.drops
            isMoving = motion.step(1.0 / 120, layout, hot: hot, pointer: pointer, isOpen: isOpen, showsNames: showsNames)
            for (old, new) in zip(before, motion.drops) {
                largest = max(largest, hypot(new.point.x - old.point.x, new.point.y - old.point.y))
            }
        }
        return (largest, isMoving)
    }

    @Test("A new place changes the form without a jump")
    func formChangesSmoothly() {
        let side = Self.layout(1, 0.5), corner = Self.layout(1, 0)
        var motion = MiniBoxCenterMotion()
        motion.start(7, at: side.dot)
        let opened = Self.run(&motion, 1.6, side)
        #expect(!opened.isMoving)
        #expect(zip(motion.drops, side.slots).allSatisfy { $0.point == $1.point && $0.size == 1 && $0.name == 1 })
        let before = motion.drops
        let first = Self.run(&motion, 1.0 / 60, corner)
        let distance = hypot(corner.slots[0].point.x - before[0].point.x, corner.slots[0].point.y - before[0].point.y)
        #expect(first.largest < distance * 0.1)
        _ = Self.run(&motion, 1.6, corner)
        #expect(zip(motion.drops, corner.slots).allSatisfy { $0.point == $1.point })
        let closed = Self.run(&motion, 1, corner, isOpen: false)
        #expect(!closed.isMoving)
        #expect(motion.drops.allSatisfy { $0.point == corner.dot && $0.size == 0 && $0.name == 0 })
    }

    @Test("The icons answer to where the pointer is, not only to which one it is on")
    func pointerIsRelative() {
        let layout = Self.layout(1, 0.5)
        let home = layout.slots[3].point
        var near = MiniBoxCenterMotion(), off = MiniBoxCenterMotion()
        near.start(7, at: layout.dot)
        off.start(7, at: layout.dot)
        _ = Self.run(&near, 2, layout, hot: 3, pointer: home)
        _ = Self.run(&off, 2, layout, hot: 3, pointer: CGPoint(x: home.x, y: home.y + 20))
        #expect(near.drops[3].point == home)
        #expect(off.drops[3].point.y > home.y)
        #expect(off.drops[2].size > near.drops[2].size)
        #expect(near.drops[2].point.y > layout.slots[2].point.y)
        #expect(near.drops[4].point.y < layout.slots[4].point.y)
        // A trembling hand between two icons keeps the first one.
        let between = CGPoint(x: home.x, y: (home.y + layout.slots[2].point.y) / 2 + 1)
        #expect(layout.action(at: between, now: 3) == 3)
    }

    @Test("A pulse settles without losing the badge, and only successful jobs flash")
    func dotSignals() async throws {
        let center = MiniBoxCenterController(defaults: Self.defaults()) { [] }
        let model = center.model
        center.badge = 2
        #expect(model.flash == .attention)
        for _ in 0..<100 where model.flash != nil { try await Task.sleep(for: .milliseconds(10)) }
        center.badge = 1
        #expect(model.flash == nil && center.badge == 1)

        let first = UUID(), second = UUID()
        model.signal(.started(first))
        model.signal(.started(second))
        model.signal(.cancelled(first))
        model.signal(.finished(first))
        #expect(model.working && model.flash == nil)
        model.signal(.finished(second))
        #expect(!model.working && model.flash == .success && center.badge == 1)
        center.badge = 0
        #expect(model.badge == 0)
    }

    @Test("A hidden action leaves the center and the choice is kept")
    func hiddenActionIsKept() {
        let defaults = Self.defaults()
        let registry = Self.registry(defaults)
        let make = { MiniBoxCenterController(defaults: defaults) { MiniBoxCatalog.centerActions(in: registry) } }
        make().setShown(false, "snapshot")
        #expect(!make().shownActions.contains { $0.id == "snapshot" })
        make().setShown(true, "snapshot")
        #expect(make().shownActions.contains { $0.id == "snapshot" })
    }

    @Test("The kept places stand together at the top of the ring")
    func leadIsOnTop() {
        let layout = Self.layout(0.5, 0.5, count: 10, lead: 3)
        #expect(layout.form == .ring)
        let heights = layout.slots.map(\.point.y)
        #expect(Set(heights.indices.sorted { heights[$0] > heights[$1] }.prefix(3)) == [0, 1, 2])
        #expect(abs(layout.slots[1].point.x - layout.dot.x) < 0.01)
    }

    @Test("Only finished lines become ideas, and never more than three")
    func ideasFromLines() {
        let half = "TEXTO Resumir o erro\nDIAGRAMA: Mostrar o fluxo\nRESPOSTA Responder a"
        #expect(CenterGlance.ideas(half, isComplete: false) == [.init(title: "Resumir o erro", draws: false), .init(title: "Mostrar o fluxo", draws: true)])
        #expect(CenterGlance.ideas(half, isComplete: true).count == 3)
        #expect(CenterGlance.ideas("1. TEXTO - Criar lista\nAqui estão as ações\n\n- resposta **Pedir prazo**", isComplete: true).map(\.title) == ["Criar lista", "Pedir prazo"])
        #expect(CenterGlance.ideas(String(repeating: "TEXTO Fazer isto\n", count: 6), isComplete: true).count == 3)
        #expect(CenterGlance.ideas("", isComplete: false).isEmpty)
    }

    @Test("What the center read leaves without keys in it")
    func evidenceHidesSecrets() {
        let glance = CenterGlance(app: "Terminal", window: "deploy", selection: "", screen: "token=sk-abcdefghijklmnopqrstuvwxyz0123456789 deploy falhou")
        #expect(glance.isUseful)
        #expect(!glance.evidence.contains("sk-abcdefghijklmnopqrstuvwxyz0123456789"))
        #expect(glance.evidence.contains("deploy falhou"))
        #expect(!CenterGlance(app: "Finder").isUseful)
    }

    @Test("At the pointer the fixed actions are there at once and the ideas fill the kept places")
    func ideasArrive() async throws {
        let defaults = Self.defaults()
        let registry = Self.registry(defaults)
        let center = MiniBoxCenterController(defaults: defaults) { MiniBoxCatalog.centerActions(in: registry) }
        center.pointer = { CGPoint(x: 400, y: 400) }
        let (ideas, idea) = AsyncStream<MiniBoxCenterAction>.makeStream()
        center.open(atPointer: "Editor", ideas: ideas)
        defer { center.close() }
        let model = center.model
        #expect(model.actions.count == 10)
        #expect(model.waiting == [0, 1, 2])
        #expect(model.canPick(0) == nil)
        #expect(model.canPick(3) == 3)
        let places = model.layout
        @MainActor final class Flag { var value = false }
        let picked = Flag()
        idea.yield(MiniBoxCenterAction(id: "idea.1", title: "Resumir o erro", detail: "", key: "1", symbol: "sparkles", color: .mint) { picked.value = true })
        idea.finish()
        for _ in 0..<200 where model.gone.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.gone == [1, 2])
        #expect(model.waiting.isEmpty)
        #expect(model.layout?.slots.map(\.point) == places?.slots.map(\.point))
        center.pick(1)
        #expect(model.isOpen)
        center.pick(0)
        #expect(!model.isOpen)
        for _ in 0..<200 where !picked.value { try await Task.sleep(for: .milliseconds(5)) }
        #expect(picked.value)
    }

    @Test("Center pictures", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] != nil))
    func pictures() async throws {
        let registry = Self.registry(Self.defaults())
        let model = MiniBoxCenterModel()
        model.actions = MiniBoxCatalog.centerActions(in: registry)
        model.badge = 3
        model.isOpen = true
        let wall = LinearGradient(colors: [Color(white: 0.93), Color(red: 0.55, green: 0.66, blue: 0.8)], startPoint: .top, endPoint: .bottom)
        let area = CGRect(x: 0, y: 0, width: 1000, height: 620)
        func layout(_ x: CGFloat, _ y: CGFloat) -> MiniBoxCenterLayout {
            MiniBoxCenterLayout(count: model.actions.count, dot: CGPoint(x: x, y: y), area: area, scale: 1.25)
        }
        func save(_ layout: MiniBoxCenterLayout, _ name: String) async throws {
            model.layout = layout
            let view = ZStack {
                wall
                MiniBoxCenterBloom(model: model)
                MiniBoxCenterDot(model: model, scale: 1.25).frame(width: 65, height: 65).position(x: layout.dot.x, y: 620 - layout.dot.y)
            }
            try await SurfacePreviewTests.write(view, NSSize(width: 1000, height: 620), "center-" + name)
        }
        let places = [("anel", layout(500, 310)), ("linha", layout(500, 26)), ("coluna", layout(974, 330)), ("leque", layout(974, 26)), ("leque-topo", layout(26, 594))]
        for (name, place) in places {
            var motion = MiniBoxCenterMotion()
            motion.start(model.actions.count, at: place.dot)
            model.hot = nil
            _ = Self.run(&motion, 2, place)
            model.drops = motion.drops
            try await save(place, name)
            model.hot = 3
            _ = Self.run(&motion, 2, place, hot: 3, pointer: place.slots[3].point)
            model.drops = motion.drops
            try await save(place, name + "-sobre")
        }
        // At the pointer: first the kept places, then two ideas.
        let fixed = model.actions
        func idea(_ index: Int, _ title: String, _ symbol: String) -> MiniBoxCenterAction {
            MiniBoxCenterAction(id: "idea.\(index)", title: title, detail: "Com o que está em Xcode", key: Character("\(index)"), symbol: symbol, color: .mint, shortcut: "\(index)") {}
        }
        model.subject = "Xcode"
        model.hot = nil
        for (name, spot) in [("cursor", CGPoint(x: 500, y: 310)), ("cursor-canto", CGPoint(x: 930, y: 60)), ("cursor-lado", CGPoint(x: 40, y: 330))] {
            let place = MiniBoxCenterLayout(count: 10, lead: 3, dot: spot, area: area, scale: 1.25)
            model.actions = (0..<3).map(MiniBoxCenterAction.waiting) + fixed
            var motion = MiniBoxCenterMotion()
            motion.start(10, at: spot)
            for _ in 0..<240 { _ = motion.step(1.0 / 120, place, hot: nil, pointer: nil, isOpen: true, showsNames: true, waiting: model.waiting) }
            model.drops = motion.drops
            model.layout = place
            let view = ZStack { wall; MiniBoxCenterBloom(model: model) }
            try await SurfacePreviewTests.write(view, NSSize(width: 1000, height: 620), "center-\(name)-lendo")
            model.actions = [idea(1, "Explicar o erro de build", "sparkles"), idea(2, "Desenhar o fluxo do login", "point.3.connected.trianglepath.dotted"), idea(3, "Escrever o teste que falta", "sparkles")] + fixed
            for _ in 0..<240 { _ = motion.step(1.0 / 120, place, hot: nil, pointer: nil, isOpen: true, showsNames: true) }
            model.drops = motion.drops
            try await SurfacePreviewTests.write(view, NSSize(width: 1000, height: 620), "center-\(name)-ideias")
        }
        model.subject = nil
        model.actions = fixed
        // From the side to the corner.
        var motion = MiniBoxCenterMotion()
        model.hot = nil
        motion.start(model.actions.count, at: places[2].1.dot)
        for (index, time) in [0.05, 0.05, 0.08, 1.5].enumerated() {
            _ = Self.run(&motion, time, places[2].1)
            model.drops = motion.drops
            if index < 3 { try await save(places[2].1, "abre-\(index)") }
        }
        for (index, time) in [0.05, 0.06, 0.1].enumerated() {
            _ = Self.run(&motion, time, places[3].1, showsNames: false)
            model.drops = motion.drops
            try await save(places[3].1, "muda-\(index)")
        }
    }

    @Test("Screen OCR keeps multi-column table rows intact and ordered top-to-bottom")
    func tableRowsStayIntact() {
        let pieces: [CenterGlance.RecognizedPiece] = [
            .init(box: CGRect(x: 0.55, y: 0.80, width: 0.15, height: 0.025), text: "Score"),
            .init(box: CGRect(x: 0.10, y: 0.802, width: 0.20, height: 0.025), text: "Model"),
            .init(box: CGRect(x: 0.80, y: 0.799, width: 0.12, height: 0.025), text: "Speed"),
            .init(box: CGRect(x: 0.10, y: 0.70, width: 0.25, height: 0.025), text: "Qwen3.8-Flash"),
            .init(box: CGRect(x: 0.80, y: 0.702, width: 0.12, height: 0.025), text: "147 tok/s"),
            .init(box: CGRect(x: 0.55, y: 0.698, width: 0.15, height: 0.025), text: "84.2%"),
            .init(box: CGRect(x: 0.10, y: 0.60, width: 0.25, height: 0.025), text: "Qwen4-35B"),
            .init(box: CGRect(x: 0.55, y: 0.601, width: 0.15, height: 0.025), text: "79.1%")
        ]
        let assembled = CenterGlance.assembleRows(pieces, nearY: 0.70, limit: 1_000)
        #expect(assembled == """
        Model | Score | Speed
        Qwen3.8-Flash | 84.2% | 147 tok/s
        Qwen4-35B | 79.1%
        """)
    }
}
