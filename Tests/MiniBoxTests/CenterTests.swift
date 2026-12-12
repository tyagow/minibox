import AppKit
import Foundation
import SwiftUI
import Testing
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

    @Test("Every action stays on the screen, wherever the dot is", arguments: [0.03, 0.5, 0.97], [true, false])
    func staysOnScreen(height: Double, onLeft: Bool) {
        let screen = CGRect(x: 100, y: 50, width: 1200, height: 800)
        let inset = MiniBoxCenterLayout.inset(1.25)
        let x = onLeft ? screen.minX + inset : screen.maxX - inset
        let dot = CGPoint(x: x, y: screen.minY + screen.height * height)
        let layout = MiniBoxCenterLayout(count: 7, dot: dot, visible: screen, onLeft: onLeft, scale: 1.25)
        #expect(screen.contains(layout.frame))
        #expect(abs(layout.frame.maxY - layout.dot.y - dot.y) < 0.01)
        #expect(abs(layout.frame.minX + layout.dot.x - dot.x) < 0.01)
        for index in 0..<7 {
            let bubble = layout.bubble(index)
            #expect(bubble.y - layout.radius >= 0 && bubble.y + layout.radius <= layout.frame.height)
            #expect(layout.action(at: bubble) == index)
        }
        #expect(layout.action(at: layout.dot) == nil)
    }

    @Test("The drops start in the dot and come to rest in their place")
    func motionEnds() {
        for index in 0..<7 {
            let start = MiniBoxCenterMotion.progress(index, at: 0, opening: true, nearest: 3)
            let end = MiniBoxCenterMotion.progress(index, at: MiniBoxCenterMotion.settle, opening: true, nearest: 3)
            let closed = MiniBoxCenterMotion.progress(index, at: 0.23, opening: false, nearest: 3)
            #expect(start == 0)
            #expect(abs(end - 1) < 0.01)
            #expect(closed == 0)
        }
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

    @Test("Center pictures", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] != nil))
    func pictures() async throws {
        let registry = Self.registry(Self.defaults())
        let model = MiniBoxCenterModel()
        model.actions = MiniBoxCatalog.centerActions(in: registry)
        model.badge = 3
        let screen = CGRect(x: 0, y: 0, width: 520, height: 520)
        let layout = MiniBoxCenterLayout(count: model.actions.count, dot: CGPoint(x: 520 - 26, y: 260), visible: screen, onLeft: false, scale: 1.25)
        model.layout = layout
        model.isOpen = true
        let wall = LinearGradient(colors: [Color(white: 0.93), Color(red: 0.55, green: 0.66, blue: 0.8)], startPoint: .top, endPoint: .bottom)
        for (name, moment, hot) in [("a", 0.06, nil), ("b", 0.12, nil), ("c", 0.18, nil), ("d", 0.26, nil), ("e", 3, nil), ("f", 3, 3)] as [(String, Double, Int?)] {
            model.hot = hot
            let view = ZStack {
                wall
                MiniBoxCenterBloom(model: model, moment: moment).position(x: layout.frame.midX, y: 520 - layout.frame.midY)
                MiniBoxCenterDot(model: model, scale: 1.25).frame(width: 65, height: 65).position(x: 520 - 26, y: 260)
            }
            try await SurfacePreviewTests.write(view, NSSize(width: 520, height: 520), "center-" + name)
        }
    }
}
