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

    @Test("Depth follows dimensions alone and an urgent arrival leaves the active decision in place")
    func depth() throws {
        try isolated { defaults, store in
            let state = MiniBoxSurfaceState(width: 900, height: 68, defaults: defaults)
            #expect(state.depth == .whisper)
            state.height = 180
            #expect(state.depth == .stack)
            state.height = 181
            state.width = 639
            #expect(state.depth == .stack)
            state.width = 640
            #expect(state.depth == .wideSplit)
            let item = try #require(store.post(text: "Original", interaction: decision()))
            let hud = TickerHUDController(store: store, config: .init(defaults: defaults),
                                          deckStore: .init(defaults: defaults), state: state, defaults: defaults)
            hud.open(item)
            let urgent = try #require(store.post(text: "Urgente", priority: .breaking, interaction: decision()))
            state.select(urgent.id)
            #expect(state.isUserEditing && state.selectedItemID == item.id)
            #expect(hud.frozenItems?.map(\.id) == [item.id])
            #expect(store.pendingActionItems.count == 2)
            hud.closeDetail()
            #expect(!state.isUserEditing && hud.visibleItems.first?.id == urgent.id)
        }
    }

    @Test("A dock round trip preserves form, focus, selection and the Observer click requirement")
    func transfer() throws {
        try isolated { defaults, store in
            let bus = MiniBoxUnifiedSurfaceBus(defaults: defaults)
            let item = try #require(store.post(text: "Revisar", interaction: decision()))
            bus.setPaneMode(.tickerOnly)
            bus.state.select(item.id)
            bus.state.isUserEditing = true
            let session = store.decisions
            let draft = session.draft(for: item)
            draft.stage("Prévia", for: item)
            draft.inputText = "  👩🏽‍💻 Olá\n  "
            draft.formValues = ["reason": "ação"]
            draft.checkedIDs = ["list": ["a"]]
            draft.selectedChoices = ["choice": ["b"]]
            draft.pendingInputActionID = "review"
            draft.focusedField = .form("reason")
            draft.selection = NSRange(location: 1, length: 2)
            bus.detach()
            #expect(bus.detached && !bus.expanded && bus.state.isUserEditing)
            bus.dock()
            #expect(bus.paneMode == .tickerOnly && !bus.detached && bus.state.isUserEditing)
            let docked = session.draft(for: item)
            #expect(docked === draft && docked.inputText == "  👩🏽‍💻 Olá\n  ")
            bus.detach()
            #expect(bus.state.selectedItemID == item.id && session.draft(for: item) === docked)
            #expect(docked.focusedField == .form("reason") && docked.selection == NSRange(location: 1, length: 2))
            #expect(docked.pendingInputActionID == "review" && docked.stagedObserverNote != nil)
            #expect(session.commit(docked, actionID: "review", explicitClick: false, store: store) == nil)
            #expect(store.pendingActionItems.count == 1)
            let result = session.commit(docked, actionID: "review", explicitClick: true, store: store)
            guard case let .committed(response) = result else { Issue.record("Expected one persisted reply"); return }
            #expect(response.formValues == ["reason": "ação"])
            #expect(response.checkedIDs == ["list": ["a"]])
            #expect(response.selectedChoices == ["choice": ["b"]])
            #expect(session.commit(docked, actionID: "review", explicitClick: true, store: store) == nil)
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

    @Test("Only explicit acceptance persists an app example and undo restores the exact previous profile")
    func example() throws {
        try isolated { defaults, _ in
            let apps = MiniBoxAppContextStore(defaults: defaults, observeWorkspace: false)
            let before = MiniBoxSurfaceRule(frame: nil, filters: [], mute: false)
            let after = MiniBoxSurfaceRule(frame: .init(x: -40, y: 60, width: 670, height: 480),
                                           filters: [.source("Codex")], mute: true)
            apps.suggestSurface(before: before, after: after)
            #expect(apps.suggestion == nil)
            apps.handleAppActivation(bundleIdentifier: "us.zoom.xos", appName: "Zoom", appPath: nil)
            let old = try #require(apps.activeProfile)
            apps.suggestSurface(before: before, after: after)
            #expect(apps.suggestion?.name == "Zoom" && apps.activeProfile == old)
            apps.acceptSurface()
            let reloaded = MiniBoxAppContextStore(defaults: defaults, observeWorkspace: false)
            #expect(reloaded.profiles.first { $0.id == old.id }?.surfaceRule == after)
            #expect(apps.undoSurface() == before && apps.activeProfile == old)
            apps.suggestSurface(before: before, after: after)
            apps.handleAppActivation(bundleIdentifier: "com.apple.dt.xcode", appName: "Xcode", appPath: nil)
            #expect(apps.suggestion == nil)
        }
    }

    @Test("Deck migration retains filter semantics and all hidden decisions stay reachable")
    func filters() throws {
        try isolated { defaults, store in
            let deck = TickerWidgetDeckStore(defaults: defaults)
            let spec = deck.addWidget(.init(title: "Plantão", channels: ["ops", "containment"],
                                            priorities: [.urgent], onlyPendingActions: true, searchQuery: "revisar"))
            let state = MiniBoxSurfaceState(defaults: defaults)
            let hud = TickerHUDController(store: store, config: .init(defaults: defaults), deckStore: deck, state: state, defaults: defaults)
            hud.migrateDeck()
            hud.migrateDeck()
            #expect(MiniBoxSurfaceState(defaults: defaults).savedFilterViews == [spec.savedView])
            let first = try #require(store.post(text: "Revisar", source: "Codex", channel: "ops",
                                                priority: .urgent, interaction: decision()))
            let other = try #require(store.post(text: "Revisar", source: "Agent", channel: "containment",
                                                priority: .urgent, interaction: decision()))
            state.pinnedFilters = spec.savedView.filters
            #expect(hud.visibleItems == store.activeItems.filter(spec.matches))
            state.pinnedFilters += [.source("Codex"), .status("Sua decisão")]
            #expect(hud.visibleItems.map(\.id) == [first.id])
            #expect(hud.outside.map(\.id) == [other.id])
            hud.revealOutside()
            #expect(state.selectedItemID == other.id && hud.outside.isEmpty)
        }
    }

    @Test("Read checkpoints report changed lines, severity, replies, repeat updates and evict by last open")
    func changes() throws {
        try isolated { defaults, _ in
            let engine = TickerReadDiffEngine(defaults: defaults)
            var item = TickerItem(text: "Plano", fullContent: "a\nb\nc", interaction: decision())
            #expect(engine.open(item).isEmpty)
            item.fullContent = "a\nd\nc"
            item.priority = .breaking
            item.interaction?.threadMessages.append(.init(role: .agent, author: "Codex", text: "Novo"))
            let diff = engine.open(item)
            #expect(diff.map(\.label) == ["Prioridade", "Mensagens", "Conteúdo"])
            #expect(diff.last == .init(label: "Conteúdo", before: "b", after: "d"))
            #expect(TickerReadDiffEngine(defaults: defaults).open(item).isEmpty)
            item.updatedAt.addTimeInterval(1)
            #expect(engine.open(item).first?.label == "Atualização")
            for i in 0..<300 { _ = engine.open(.init(text: "Item \(i)")) }
            #expect(engine.count == 300)
            item.text = "Evicted"
            #expect(TickerReadDiffEngine(defaults: defaults).open(item).isEmpty)
        }
    }
}
