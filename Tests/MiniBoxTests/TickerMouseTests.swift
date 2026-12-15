import AppKit
@testable import MiniBoxCore
import Testing
@testable import TickerTool

/// Synthetic mouse events exercise the real HUD offscreen, without borrowing the keyboard.
@MainActor @Suite("Ticker answers to the mouse", .serialized)
struct TickerMouseTests {
    @MainActor private final class Desk {
        let hud: TickerHUDController
        let store: TickerStore
        var window: NSWindow
        private let suite: String

        init(_ view: TickerHUDPresentation) async throws {
            _ = NSApplication.shared
            suite = "minibox.test.mouse.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            store = TickerStore(storageURL: FileManager.default.temporaryDirectory.appendingPathComponent(suite).appendingPathComponent("board.json"))
            let config = TickerConfigStore(defaults: defaults)
            config.autoShowOnIncoming = false
            hud = TickerHUDController(store: store, config: config, defaults: defaults, reader: TickerReader { _, _ in nil })
            let controller = hud
            controller.present(view)
            window = try #require(NSApp.windows.first { $0.delegate === controller })
            try #require(!window.isVisible && !window.canBecomeKey)
            try #require(NSApp.activationPolicy() != .regular)
            try await pause(0.4)
        }

        func pause(_ seconds: Double) async throws {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                Self.turn()
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        private static func turn() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        private var resizing: TickerSurfaceResizeNSView?
        func send(_ type: NSEvent.EventType, _ point: NSPoint) throws {
            let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                                                        pressure: type == .leftMouseUp ? 0 : 1))
            // Offscreen windows do not dispatch to controls. Hit-test the real
            // resize handle and keep it for the whole drag, just as AppKit does.
            if type == .leftMouseDown, let content = window.contentView {
                content.layoutSubtreeIfNeeded()
                resizing = content.hitTest(content.superview?.convert(point, from: nil) ?? point) as? TickerSurfaceResizeNSView
            }
            guard let resizing else { NSApp.sendEvent(event); return }
            switch type {
            case .leftMouseDown: resizing.mouseDown(with: event)
            case .leftMouseDragged: resizing.mouseDragged(with: event)
            default: resizing.mouseUp(with: event); self.resizing = nil
            }
        }
        func close() {
            hud.hideHUD()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
    }

    @discardableResult
    private func ask(_ desk: Desk) throws -> TickerItem {
        let codex = TickerAuthenticatedPrincipal(id: "codex", displayName: "Codex", scope: .tickerOnly, isLegacyToken: false)
        let state = TickerInteractionState(provenance: "Codex", ownerPrincipalID: "codex", actions: [.init(id: "a", label: "Apagar"), .init(id: "b", label: "Esperar")])
        return try #require(desk.store.postWithOutcome(text: "Apagar a tabela?", fullContent: "A tabela não recebe gravação há 94 dias.",
                                                       source: "Codex", interaction: state, principal: codex)).item
    }

    private func drag(_ desk: Desk, from point: NSPoint, by move: NSPoint) async throws {
        defer { MiniBoxWindowDrag.shared.pointer = { NSEvent.mouseLocation } }
        MiniBoxWindowDrag.shared.pointer = { .zero }
        try desk.send(.leftMouseDown, point)
        try await desk.pause(0.03)
        MiniBoxWindowDrag.shared.pointer = { move }
        for _ in 0..<2 {
            try desk.send(.leftMouseDragged, point)
            try await desk.pause(0.02)
        }
        try desk.send(.leftMouseUp, point)
        try await desk.pause(0.1)
    }

    @Test("Every point of the header moves the window, also on a button, and the button does nothing", arguments: [TickerHUDPresentation.bar, .list])
    func headerMovesTheWindow(view: TickerHUDPresentation) async throws {
        let desk = try await Desk(view)
        defer { desk.close() }
        let size = desk.window.frame.size
        for sample in stride(from: CGFloat(12), to: size.width, by: 40) {
            // A 1080 pt display gives a 734 pt bar. Its last sample (732) hits the 7 pt resize handle.
            let x = min(sample, size.width - 12)
            let before = desk.window.frame
            try await drag(desk, from: NSPoint(x: x, y: size.height - (view == .bar ? size.height / 2 : 22)), by: NSPoint(x: 40, y: -20))
            #expect(desk.window.frame == before.offsetBy(dx: 40, dy: -20), "x \(x)")
            #expect(desk.hud.config.isHUDVisible && desk.hud.presentation == view)
        }
    }

    @Test("An open message resizes from its edges and corners, and its back button answers")
    func openMessage() async throws {
        let desk = try await Desk(.bar)
        defer { desk.close() }
        desk.hud.open(try ask(desk))
        try await desk.pause(0.8)
        for (point, move, growth) in [(NSPoint(x: -3, y: 200), NSPoint(x: 30, y: 0), CGSize(width: 30, height: 0)),
                                      (NSPoint(x: -18, y: 18), NSPoint(x: 20, y: -20), CGSize(width: 20, height: 20)),
                                      (NSPoint(x: 18, y: 18), NSPoint(x: -20, y: -20), CGSize(width: 20, height: 20))] {
            let before = desk.window.frame.size
            try await drag(desk, from: NSPoint(x: point.x < 0 ? before.width + point.x : point.x, y: point.y), by: move)
            let after = desk.window.frame.size
            #expect(CGSize(width: after.width - before.width, height: after.height - before.height) == growth)
        }
        // A hidden hosting view cannot dispatch a SwiftUI click. Check that
        // the resize handles leave Back clear, then invoke the header's action.
        let content = try #require(desk.window.contentView)
        content.layoutSubtreeIfNeeded()
        let point = NSPoint(x: 26, y: desk.window.frame.height - 22)
        let hit = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
        try #require(hit === content)
        TickerRadarChrome.backButton(desk.hud).action()
        #expect(desk.hud.state.selectedItemID == nil)
    }

    @Test("After the answer the message leaves and the window is a bar again, where the user left it")
    func leavesAfterTheAnswer() async throws {
        let desk = try await Desk(.bar)
        defer { desk.close() }
        let item = try ask(desk)
        desk.hud.open(item)
        try await desk.pause(0.6)
        let size = desk.window.frame.size
        try await drag(desk, from: NSPoint(x: 200, y: size.height - 22), by: NSPoint(x: 60, y: -50))
        let moved = desk.window.frame
        #expect(desk.hud.askSender("quem usa?", about: item))
        #expect(desk.hud.sentID == item.id)
        try await desk.pause(1.6)
        #expect(desk.hud.state.selectedItemID == nil && desk.hud.sentID == nil)
        #expect(desk.hud.presentation == .bar)
        #expect(abs(desk.window.frame.midX - moved.midX) <= 1 && abs(desk.window.frame.maxY - moved.maxY) <= 1)
        #expect(desk.hud.answeredID == item.id, "One click on the bar opens it again")
    }
}
