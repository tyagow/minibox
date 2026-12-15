import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// W16F: a click on a choice that closes the card waits ~4 s with "Desfazer" before anything is sent, and an action of
/// another visual option first shows that option and sends it. Invented cards only.
@MainActor @Suite("Radar safe choices: undo window and option match", .serialized)
struct RadarSafeChoiceTests {
    private struct Radar {
        let store: TickerStore
        let controller: TickerHUDController
        let cleanup: () -> Void
    }

    private static func radar() throws -> Radar {
        let suite = "minibox.test.safechoice.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let reader = TickerReader(defaults: defaults) { _, _ in
            #"{"veredito":"precisa","frase":"Uma escolha inventada.","motivo":"inventado","falta":[],"fatos":[],"trecho":""}"#
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.isHUDVisible = false
        let controller = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                             place: .main, defaults: defaults, reader: reader)
        // The window never ends by itself in these tests: each one ends it with fire or cancel.
        controller.choiceUndo.sleep = { _ in try? await Task.sleep(for: .seconds(3600)) }
        return Radar(store: store, controller: controller) {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// The Estúdio card of the complaint, with invented content: three image options and pick_a / pick_b / pick_c.
    private static func studioCard(_ store: TickerStore) throws -> TickerItem {
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
        let mock = TickerParsedVisualMock(
            mockID: "invented-bike-poster", title: "Cartaz inventado", viewport: .init(width: 800, height: 540), allowPins: true,
            variants: ["a", "b", "c"].map { TickerParsedVisualMockVariant(id: $0, label: "Opção \($0.uppercased())",
                                                                          payload: .imageBase64(dataBase64: png, format: .png, byteCount: 68)) })
        let actions: [TickerCardAction] = [
            .init(id: "pick_a", label: "A · Linha Clássica", style: .primary),
            .init(id: "pick_b", label: "B · Linha de Receita"),
            .init(id: "pick_c", label: "C · Linha Noturna"),
        ]
        return try #require(store.post(text: "Qual cartaz inventado fica?", source: "Estúdio de teste",
                                       visual: TickerVisualPayload(visualMock: mock),
                                       interaction: TickerInteractionState(templateID: "visual_review", actions: actions)))
    }

    @Test("Option match: pick_b ↔ b, letter labels, and an option claimed twice belongs to no action")
    func optionMatch() {
        let variants = ["a", "b", "c"].map { TickerVariantActionMatch.Variant(id: $0, label: "Opção \($0)") }
        let byID = TickerVariantActionMatch.map(actions: [.init(id: "pick_a", label: "Esta"), .init(id: "choose-b", label: "Outra"),
                                                          .init(id: "c", label: "Terceira")], variants: variants)
        #expect(byID == ["pick_a": "a", "choose-b": "b", "c": "c"])
        let byLabel = TickerVariantActionMatch.map(actions: [.init(id: "x1", label: "A · Linha Clássica"), .init(id: "x2", label: "Opção B"),
                                                             .init(id: "x3", label: "C: noturna"), .init(id: "x4", label: "A partir de amanhã")],
                                                   variants: variants)
        #expect(byLabel == ["x1": "a", "x2": "b", "x3": "c"])
        let twice = TickerVariantActionMatch.map(actions: [.init(id: "pick_a", label: "A"), .init(id: "approve_a", label: "Aprovar A")],
                                                 variants: variants)
        #expect(twice.isEmpty)
        #expect(TickerVariantActionMatch.map(actions: [.init(id: "pick_a", label: "A")], variants: [variants[0]]).isEmpty)
    }

    @Test("Which clicks wait: closing or option choices do; typed answers and confirmed clicks do not")
    func applies() {
        #expect(TickerChoiceUndo.applies(to: .init(id: "ok", label: "Ok"), choosesVariant: false, confirmed: false))
        #expect(!TickerChoiceUndo.applies(to: .init(id: "ok", label: "Ok"), choosesVariant: false, confirmed: true))
        #expect(!TickerChoiceUndo.applies(to: .init(id: "w", label: "Escrever", requiresInput: true), choosesVariant: false, confirmed: false))
        #expect(!TickerChoiceUndo.applies(to: .init(id: "m", label: "Mais", closesCard: false), choosesVariant: false, confirmed: false))
        #expect(TickerChoiceUndo.applies(to: .init(id: "pick_b", label: "B", closesCard: false), choosesVariant: true, confirmed: false))
    }

    @Test("State machine: cancel sends nothing; the end of the window commits exactly once")
    func stateMachine() async {
        let undo = TickerChoiceUndo()
        undo.sleep = { _ in }
        var commits = 0, restores = 0
        let id = UUID()
        func choice() -> TickerPendingChoice {
            TickerPendingChoice(itemID: id, actionID: "ok", label: "Ok", variantID: nil, variantLetter: nil,
                                previousVariantID: nil, startedAt: Date(), duration: 4)
        }
        // Cancel before the window ends.
        let manual = TickerChoiceUndo()
        manual.sleep = { _ in try? await Task.sleep(for: .seconds(3600)) }
        #expect(manual.schedule(choice(), restore: { restores += 1 }) { commits += 1 })
        #expect(!manual.schedule(choice()) { commits += 100 })
        #expect(manual.pending[id]?.actionID == "ok")
        #expect(manual.cancel(id))
        #expect(!manual.cancel(id))
        manual.fire(id)
        #expect(commits == 0 && restores == 1 && manual.pending.isEmpty)

        // The window ends by itself.
        #expect(undo.schedule(choice()) { commits += 1 })
        await undo.settle(id)
        #expect(commits == 1 && undo.pending.isEmpty)
        undo.fire(id)
        #expect(commits == 1)
        #expect(choice().headline == "Enviando “Ok”…")
        #expect(choice().progress(at: choice().startedAt.addingTimeInterval(2)) > 0.49)
    }

    @Test("Open card: click → pending → Desfazer sends nothing and the card stays open")
    func cancelSendsNothing() throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let item = try Self.studioCard(radar.store)
        let draft = radar.store.decisions.draft(for: item)
        let pickA = try #require(item.interaction?.actions.first)
        #expect(radar.controller.scheduleChoice(pickA, for: item, draft: draft, confirmed: false))
        #expect(radar.controller.choiceUndo.pending[item.id]?.headline == "Enviando “A · Linha Clássica”…")
        #expect(radar.store.items.first { $0.id == item.id }?.hasPendingInteraction == true)
        radar.controller.choiceUndo.cancel(item.id)
        #expect(radar.store.items.first { $0.id == item.id }?.interaction?.response == nil)
        #expect(radar.store.items.first { $0.id == item.id }?.hasPendingInteraction == true)
    }

    @Test("Open card: the end of the window sends exactly one response with the action and its option")
    func timeoutSendsOnce() throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let item = try Self.studioCard(radar.store)
        let draft = radar.store.decisions.draft(for: item)
        let pickA = try #require(item.interaction?.actions.first)
        #expect(radar.controller.scheduleChoice(pickA, for: item, draft: draft, confirmed: false))
        // A second click during the window adds nothing.
        #expect(radar.controller.scheduleChoice(pickA, for: item, draft: draft, confirmed: false))
        radar.controller.choiceUndo.fire(item.id)
        radar.controller.choiceUndo.fire(item.id)
        let response = try #require(radar.store.items.first { $0.id == item.id }?.interaction?.response)
        #expect(response.actionID == "pick_a" && response.selectedVariantID == "a")
        #expect(radar.store.items.first { $0.id == item.id }?.hasPendingInteraction == false)
    }

    @Test("Mismatch: tab A on screen, click B → the tab switches to B, Desfazer brings A back, sending sends b")
    func mismatchSwitchesAndSendsTheMatchingOption() throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let item = try Self.studioCard(radar.store)
        let draft = radar.store.decisions.draft(for: item)
        #expect(draft.selectedVisualVariantID == "a")
        let pickB = try #require(item.interaction?.actions.first { $0.id == "pick_b" })

        #expect(radar.controller.scheduleChoice(pickB, for: item, draft: draft, confirmed: false))
        let waiting = try #require(radar.controller.choiceUndo.pending[item.id])
        #expect(waiting.switchedVariant && waiting.variantID == "b" && waiting.previousVariantID == "a")
        #expect(waiting.headline == "Você escolheu B · Linha de Receita")
        #expect(draft.selectedVisualVariantID == "b")
        radar.controller.choiceUndo.cancel(item.id)
        #expect(draft.selectedVisualVariantID == "a")
        #expect(radar.store.items.first { $0.id == item.id }?.interaction?.response == nil)

        // Again, and this time the window ends; even if the tab moved to C meanwhile, b is sent.
        #expect(radar.controller.scheduleChoice(pickB, for: item, draft: draft, confirmed: false))
        draft.selectedVisualVariantID = "c"
        radar.controller.choiceUndo.fire(item.id)
        let response = try #require(radar.store.items.first { $0.id == item.id }?.interaction?.response)
        #expect(response.actionID == "pick_b")
        #expect(response.selectedVariantID == "b")
    }

    @Test("A confirmed click and a remote card do not wait: they keep their own confirmation flow")
    func confirmedSkipsTheWindow() throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let item = try Self.studioCard(radar.store)
        let draft = radar.store.decisions.draft(for: item)
        let pickC = try #require(item.interaction?.actions.last)
        #expect(!radar.controller.scheduleChoice(pickC, for: item, draft: draft, confirmed: true))
        #expect(radar.controller.choiceUndo.pending.isEmpty)
        radar.controller.commitChoice(pickC, for: item, draft: draft)
        let response = try #require(radar.store.items.first { $0.id == item.id }?.interaction?.response)
        #expect(response.actionID == "pick_c" && response.selectedVariantID == "c")
    }
}
