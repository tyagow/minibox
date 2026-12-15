import AppKit
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// W16I (2026-12-15): plain 1 to 5 choose the Radar's lens in the main window too, never while a field types and never
/// on another place; and one order for Esc: the large viewer, then a choice in its undo window, then the window's own Esc.
/// Invented cards only.
@MainActor @Suite("Radar keys: lens numbers in the main window and the Esc order", .serialized)
struct RadarKeyOrderTests {
    private struct Radar {
        let store: TickerStore
        let main: TickerHUDController
        let floating: TickerHUDController
        let cleanup: () -> Void
    }

    private static func radar() throws -> Radar {
        let suite = "minibox.test.keyorder.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let reader = TickerReader(defaults: defaults) { _, _ in
            #"{"veredito":"precisa","frase":"Uma escolha inventada.","motivo":"inventado","falta":[],"fatos":[],"trecho":""}"#
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.isHUDVisible = false
        func make(_ place: TickerRadarPlace) -> TickerHUDController {
            let controller = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                                 place: place, defaults: defaults, reader: reader)
            // The undo window never ends by itself here: each test ends it with Esc or not at all.
            controller.choiceUndo.sleep = { _ in try? await Task.sleep(for: .seconds(3600)) }
            return controller
        }
        return Radar(store: store, main: make(.main), floating: make(.floating)) {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func key(_ characters: String, keyCode: UInt16, in window: NSWindow?,
                            modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                      windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters,
                                      charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
    }

    private static let digitKeyCodes: [String: UInt16] = ["1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22]
    private static let escape = "\u{1b}"

    private static func window() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    /// A choice that waits in its undo window; `commits` counts what would have been sent.
    private final class Sent { var commits = 0 }

    @discardableResult
    private static func pending(_ controller: TickerHUDController, item: UUID, label: String = "Publicar",
                                startedAt: Date = Date(), sent: Sent) -> Bool {
        controller.choiceUndo.schedule(TickerPendingChoice(itemID: item, actionID: "ok", label: label, variantID: nil,
                                                           variantLetter: nil, previousVariantID: nil,
                                                           startedAt: startedAt, duration: TickerChoiceUndo.window)) {
            sent.commits += 1
        }
    }

    // MARK: Lens keys

    @Test("Key → lens: 1 to 5 in the segment's order; other digits, modifiers and typing choose nothing")
    func keyToLens() {
        for (index, lens) in TickerHUDPresentation.radarModes.enumerated() {
            #expect(TickerLensKeys.lens(key: String(index + 1), modifiers: [], typing: false) == lens)
            // The keypad's 1 is still a 1.
            #expect(TickerLensKeys.lens(key: String(index + 1), modifiers: .numericPad, typing: false) == lens)
        }
        #expect(TickerRadarChrome.lenses.map(\.shortcut) == ["1", "2", "3", "4", "5", "6"])
        for key in ["0", "7", "9", "05", "+1", "x", ""] {
            #expect(TickerLensKeys.lens(key: key, modifiers: [], typing: false) == nil, "\(key) chose a lens")
        }
        #expect(TickerLensKeys.lens(key: nil, modifiers: [], typing: false) == nil)
        for modifier: NSEvent.ModifierFlags in [.command, .option, .control, .shift] {
            #expect(TickerLensKeys.lens(key: "2", modifiers: modifier, typing: false) == nil)
        }
        #expect(TickerLensKeys.lens(key: "2", modifiers: [], typing: true) == nil)
    }

    @Test("A text field, a text view or a field editor with the keyboard counts as typing")
    func typingResponders() {
        let window = Self.window()
        defer { window.close() }
        let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        let text = NSTextView(frame: NSRect(x: 10, y: 50, width: 200, height: 100))
        let plain = NSView(frame: NSRect(x: 10, y: 200, width: 20, height: 20))
        for view in [field, text, plain] { window.contentView?.addSubview(view) }
        #expect(TickerLensKeys.isTyping(field) && TickerLensKeys.isTyping(text))
        #expect(!TickerLensKeys.isTyping(plain) && !TickerLensKeys.isTyping(nil) && !TickerLensKeys.isTyping(window))
        // A field being edited hands the keyboard to the window's field editor.
        let editor = window.fieldEditor(true, for: field)
        #expect(TickerLensKeys.isTyping(editor), "The field's editor was not seen as typing")
    }

    @Test("Main window: with the Radar on screen, 1 to 5 choose the lens; a focused field keeps the digit")
    func mainWindowRoutesLensKeys() throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        // W16W: 6 stages a card in the Teatro lens; the main window's Radar must be on screen and have a card.
        radar.main.surfaceHost = TickerHostWindowBox()
        radar.store.post(text: "Decisão inventada?", source: "Agente de teste",
                         interaction: .init(actions: [.init(id: "sim", label: "Sim")]))
        for (index, lens) in TickerHUDPresentation.radarModes.enumerated().reversed() {
            #expect(MainRadarKeys.route(key: String(index + 1), modifiers: [], responder: nil, place: .radar, radar: radar.main))
            #expect(radar.main.shownLens == lens)
        }
        // The main window's own Radar changes; the detached one keeps its lens.
        #expect(radar.floating.layout.view == .list)

        radar.main.present(.list)
        #expect(!MainRadarKeys.route(key: "2", modifiers: [], responder: NSTextView(), place: .radar, radar: radar.main))
        #expect(!MainRadarKeys.route(key: "2", modifiers: [], responder: NSTextField(), place: .radar, radar: radar.main))
        #expect(!MainRadarKeys.route(key: "2", modifiers: .command, responder: nil, place: .radar, radar: radar.main))
        #expect(!MainRadarKeys.route(key: "7", modifiers: [], responder: nil, place: .radar, radar: radar.main))
        #expect(!MainRadarKeys.route(key: "2", modifiers: [], responder: nil, place: .radar, radar: nil))
        #expect(radar.main.layout.view == .list)
    }

    @Test("Main window: Chat, Estúdio, Replay, SnapShot and Ajustes keep every digit")
    func otherPlacesKeepDigits() throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        radar.main.present(.list)
        for place in MainPlace.allCases where place != .radar {
            for key in ["1", "2", "3", "4", "5"] {
                #expect(!MainRadarKeys.route(key: key, modifiers: [], responder: nil, place: place, radar: radar.main),
                        "\(place) lost the digit \(key)")
            }
        }
        #expect(radar.main.layout.view == .list)
    }

    @Test("Main window: the shell window uses a lens key before the focused view, and passes every other key on")
    func shellWindowConsumesOnlyRoutedKeys() throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        radar.main.present(.list)
        final class Shown { var place = MainPlace.radar; var passed: [String] = [] }
        let shown = Shown()
        let window = MainShellWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
                                     backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.routeKey = { event in
            let used = MainRadarKeys.route(event, in: window, place: shown.place, radar: radar.main)
            if !used { shown.passed.append(event.charactersIgnoringModifiers ?? "") }
            return used
        }
        window.sendEvent(try Self.key("3", keyCode: 20, in: window))
        #expect(radar.main.layout.view == .focus && shown.passed.isEmpty)

        shown.place = .chat
        window.sendEvent(try Self.key("2", keyCode: 19, in: window))
        #expect(radar.main.layout.view == .focus && shown.passed == ["2"])

        // A ⌘-digit on the Radar is not a lens key either: it goes on to the menus.
        shown.place = .radar
        window.sendEvent(try Self.key("2", keyCode: 19, in: window, modifiers: .command))
        #expect(radar.main.layout.view == .focus && shown.passed == ["2", "2"])
    }

    // MARK: Esc order

    @Test("Esc order: the viewer first, then the undo window (open card, else the latest), then the window's own Esc")
    func escapeSteps() {
        let a = UUID(), b = UUID()
        let now = Date()
        func choice(_ id: UUID, _ offset: TimeInterval) -> TickerPendingChoice {
            TickerPendingChoice(itemID: id, actionID: "ok", label: "Ok", variantID: nil, variantLetter: nil,
                                previousVariantID: nil, startedAt: now.addingTimeInterval(offset), duration: 4)
        }
        let both = [choice(a, 0), choice(b, 1)]
        #expect(TickerEscapeOrder.step(viewerOpen: true, pending: both, onlyItemID: nil, openItemID: a) == .closeViewer)
        #expect(TickerEscapeOrder.step(viewerOpen: true, pending: [], onlyItemID: nil, openItemID: nil) == .closeViewer)
        #expect(TickerEscapeOrder.step(viewerOpen: false, pending: both, onlyItemID: nil, openItemID: a) == .cancelChoice(a))
        #expect(TickerEscapeOrder.step(viewerOpen: false, pending: both, onlyItemID: nil, openItemID: nil) == .cancelChoice(b))
        #expect(TickerEscapeOrder.step(viewerOpen: false, pending: both, onlyItemID: a, openItemID: nil) == .cancelChoice(a))
        // A Teatro of another card closes; it never cancels a choice it does not show.
        #expect(TickerEscapeOrder.step(viewerOpen: false, pending: both, onlyItemID: UUID(), openItemID: nil) == .existing)
        #expect(TickerEscapeOrder.step(viewerOpen: false, pending: [], onlyItemID: nil, openItemID: a) == .existing)
    }

    @Test("Esc with the viewer open closes only the viewer; the next Esc cancels only the choice; the third goes on")
    func escapeConsumesOneStepAtATime() throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let card = try #require(radar.store.post(text: "Qual cartaz inventado fica?", source: "Estúdio de teste"))
        radar.main.open(card)
        #expect(radar.main.state.selectedItemID == card.id)
        let sent = Sent()
        #expect(Self.pending(radar.main, item: card.id, sent: sent))

        var viewerOpen = true, viewerCloses = 0
        let viewer = TickerEscapeOrder.Viewer(isOpen: { viewerOpen }, close: { viewerCloses += 1; viewerOpen = false })

        // 1. Viewer open: Esc closes it, and the choice still waits.
        #expect(TickerEscapeOrder.handleEscape(controller: radar.main, onlyItemID: nil, viewer: viewer))
        #expect(viewerCloses == 1 && radar.main.choiceUndo.pending[card.id] != nil)
        #expect(radar.main.state.selectedItemID == card.id)

        // 2. Undo window: Esc cancels it. Nothing is sent, the card stays open, the viewer is not touched again.
        #expect(TickerEscapeOrder.handleEscape(controller: radar.main, onlyItemID: nil, viewer: viewer))
        #expect(radar.main.choiceUndo.pending.isEmpty && viewerCloses == 1)
        radar.main.choiceUndo.fire(card.id)
        #expect(sent.commits == 0)
        #expect(radar.main.state.selectedItemID == card.id)
        #expect(radar.store.items.first { $0.id == card.id } != nil)

        // 3. Nothing left: Esc goes on to the window's own handler (back to the list, Foco, Teatro).
        #expect(!TickerEscapeOrder.handleEscape(controller: radar.main, onlyItemID: nil, viewer: viewer))
        #expect(viewerCloses == 1 && sent.commits == 0)
    }

    @Test("Esc on a real card's choice: Desfazer by Esc sends no response and the card keeps its question")
    func escapeCancelsARealChoice() throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let actions: [TickerCardAction] = [.init(id: "publish", label: "Publicar", style: .primary),
                                           .init(id: "hold", label: "Esperar")]
        let card = try #require(radar.store.post(text: "Publico o texto inventado?", source: "Agente de teste",
                                                 interaction: TickerInteractionState(actions: actions)))
        let draft = radar.store.decisions.draft(for: card)
        let publish = try #require(card.interaction?.actions.first)
        #expect(radar.floating.scheduleChoice(publish, for: card, draft: draft, confirmed: false))
        let closed = TickerEscapeOrder.Viewer(isOpen: { false }, close: { Issue.record("The viewer was closed") })
        #expect(TickerEscapeOrder.handleEscape(controller: radar.floating, onlyItemID: nil, viewer: closed))
        #expect(radar.floating.choiceUndo.pending.isEmpty)
        let live = try #require(radar.store.items.first { $0.id == card.id })
        #expect(live.interaction?.response == nil && live.hasPendingInteraction)
    }

    @Test("The window monitor: Esc in its window is used; other keys and other windows pass untouched")
    func monitorFiltersOnlyItsEscape() throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let host = Self.window(), other = Self.window()
        defer { host.close(); other.close() }
        let card = UUID()
        let sent = Sent()
        Self.pending(radar.main, item: card, sent: sent)
        let closed = TickerEscapeOrder.Viewer(isOpen: { false }, close: {})

        let digit = try Self.key("2", keyCode: 19, in: host)
        #expect(TickerEscapeOrder.filter(digit, window: host, controller: radar.main, onlyItemID: nil, viewer: closed) === digit)
        let elsewhere = try Self.key(Self.escape, keyCode: 53, in: other)
        #expect(TickerEscapeOrder.filter(elsewhere, window: host, controller: radar.main, onlyItemID: nil, viewer: closed) === elsewhere)
        #expect(TickerEscapeOrder.filter(elsewhere, window: nil, controller: radar.main, onlyItemID: nil, viewer: closed) === elsewhere)
        #expect(radar.main.choiceUndo.pending[card] != nil)

        let escape = try Self.key(Self.escape, keyCode: 53, in: host)
        #expect(TickerEscapeOrder.filter(escape, window: host, controller: radar.main, onlyItemID: nil, viewer: closed) == nil)
        #expect(radar.main.choiceUndo.pending.isEmpty && sent.commits == 0)
        // Nothing waits now: the same Esc reaches the window.
        #expect(TickerEscapeOrder.filter(escape, window: host, controller: radar.main, onlyItemID: nil, viewer: closed) === escape)
    }

    @Test("Teatro: Esc cancels its own card's choice first, and a choice of another card never keeps it open")
    func teatroOrder() throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let shown = UUID(), other = UUID()
        let sent = Sent()
        Self.pending(radar.floating, item: other, startedAt: Date(), sent: sent)
        let closed = TickerEscapeOrder.Viewer(isOpen: { false }, close: {})
        #expect(!TickerEscapeOrder.handleEscape(controller: radar.floating, onlyItemID: shown, viewer: closed))
        #expect(radar.floating.choiceUndo.pending[other] != nil)

        Self.pending(radar.floating, item: shown, startedAt: Date().addingTimeInterval(-10), sent: sent)
        #expect(TickerEscapeOrder.handleEscape(controller: radar.floating, onlyItemID: shown, viewer: closed))
        #expect(radar.floating.choiceUndo.pending[shown] == nil && radar.floating.choiceUndo.pending[other] != nil)
        #expect(sent.commits == 0)
    }
}
