import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

@Suite("Unified surface 4.0") @MainActor
struct UnifiedSurfaceV4Tests {
    private func isolated(_ test: (UserDefaults, TickerStore) throws -> Void) throws {
        let suite = "minibox.test.surface.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        try test(defaults, TickerStore(storageURL: folder.appendingPathComponent("queue.json")))
    }

    private func decision() -> TickerInteractionState {
        .init(actions: [.init(id: "review", label: "Revisar", requiresInput: true)], multiTurn: true)
    }

    @Test("An urgent arrival leaves the active decision in place")
    func arrivalDuringAnswer() throws {
        try isolated { defaults, store in
            let item = try #require(store.post(text: "Original", interaction: decision()))
            let hud = TickerHUDController(store: store, config: .init(defaults: defaults), defaults: defaults)
            hud.open(item)
            let urgent = try #require(store.post(text: "Urgente", priority: .breaking, interaction: decision()))
            hud.state.select(urgent.id)
            #expect(hud.state.isUserEditing && hud.state.selectedItemID == item.id)
            #expect(hud.frozenItems?.map(\.id) == [item.id])
            #expect(store.pendingActionItems.count == 2)
            hud.closeDetail()
            #expect(!hud.state.isUserEditing && hud.visibleItems.first?.id == urgent.id)
        }
    }

    @Test("Two Radars keep their own view and selection, and share one draft per question")
    func twoRadars() throws {
        try isolated { defaults, store in
            let config = TickerConfigStore(defaults: defaults)
            let floating = TickerHUDController(store: store, config: config, defaults: defaults)
            let main = TickerHUDController(store: store, config: config, place: .main, defaults: defaults)
            let item = try #require(store.post(text: "Revisar", interaction: decision()))
            main.present(.columns)
            main.present(.bar)
            #expect(main.presentation == .columns && !config.isHUDVisible)
            floating.present(.bar)
            #expect(floating.presentation == .bar && floating.layout.view == .list)
            main.open(item)
            #expect(floating.state.selectedItemID == nil && !floating.isProtected && floating.presentation == .bar)

            let session = store.decisions
            let draft = session.draft(for: item)
            draft.prepare(.init(actionID: "review", note: "Prévia", confidenceLabel: ""), for: item)
            draft.inputText = "  👩🏽‍💻 Olá\n  "
            draft.formValues = ["reason": "ação"]
            draft.checkedIDs = ["list": ["a"]]
            draft.selectedChoices = ["choice": ["b"]]
            floating.open(item)
            main.closeDetail()
            #expect(floating.state.selectedItemID == item.id && floating.isProtected)
            let other = session.draft(for: item)
            #expect(other === draft && other.inputText == "  👩🏽‍💻 Olá\n  " && other.preparedActionID == "review")
            #expect(session.commit(other, actionID: "review", explicitClick: false, store: store) == nil)
            let result = session.commit(other, actionID: "review", explicitClick: true, store: store)
            guard case let .committed(response) = result else { Issue.record("Expected one persisted reply"); return }
            #expect(response.formValues == ["reason": "ação"] && response.checkedIDs == ["list": ["a"]])
            #expect(response.selectedChoices == ["choice": ["b"]])
            #expect(session.commit(draft, actionID: "review", explicitClick: true, store: store) == nil)
            #expect(TickerHUDController(store: store, config: config, place: .main, defaults: defaults).presentation == .columns)
        }
    }

    @Test("A stale form cannot submit against updated evidence or a new conversation round")
    func invalidation() throws {
        try isolated { _, store in
            let item = try #require(store.post(text: "v1", dedupeKey: "task", interaction: decision()))
            let draft = store.decisions.draft(for: item)
            draft.inputText = "rascunho"
            var next = try #require(store.post(text: "v2", dedupeKey: "task"))
            #expect(store.decisions.commit(draft, actionID: "review", explicitClick: true, store: store) == nil)
            let current = store.decisions.draft(for: next)
            #expect(current !== draft && current.inputText.isEmpty)
            current.inputText = "v2"
            next.interaction?.threadMessages.append(.init(role: .agent, author: "Codex", text: "Outra dúvida"))
            #expect(store.decisions.draft(for: next).inputText.isEmpty)
        }
    }

    @Test("Pinned filters narrow the queue and all hidden decisions stay reachable")
    func filters() throws {
        try isolated { defaults, store in
            let hud = TickerHUDController(store: store, config: .init(defaults: defaults), defaults: defaults)
            let state = hud.state
            let first = try #require(store.post(text: "Revisar", source: "Codex", channel: "ops",
                                                priority: .urgent, interaction: decision()))
            let other = try #require(store.post(text: "Revisar", source: "Agent", channel: "containment",
                                                priority: .urgent, interaction: decision()))
            state.pinnedFilters = [.source("Codex"), .status("Sua decisão")]
            #expect(hud.visibleItems.map(\.id) == [first.id])
            #expect(hud.outside.map(\.id) == [other.id])
            hud.revealOutside()
            #expect(state.selectedItemID == other.id && hud.outside.isEmpty)
        }
    }
}
