import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

@Suite("Radar views") @MainActor
struct TickerRadarViewsTests {
    private func item(_ text: String, from source: String, channel: String = "geral", minutesAgo: Double = 1,
                      interaction: TickerInteractionState? = nil) -> TickerItem {
        var item = TickerItem(text: text, source: source, channel: channel, interaction: interaction)
        item.updatedAt = Date(timeIntervalSinceReferenceDate: 100_000).addingTimeInterval(-minutesAgo * 60)
        return item
    }
    private let now = Date(timeIntervalSinceReferenceDate: 100_000)

    @Test func groupsKeepTheOrderThatPutsTheUserFirst() {
        let items = [item("a", from: "Codex"), item("b", from: "Claude", channel: "obra"), item("c", from: "Codex", channel: "obra")]
        let place: (TickerItem) -> TickerPlacement = { $0.text == "c" ? .filtered : .goodToKnow }
        #expect(TickerRadarGroup.make(items, by: .agent, place: place).map(\.title) == ["Codex", "Claude"])
        #expect(TickerRadarGroup.make(items, by: .channel, place: place).map { $0.items.count } == [1, 2])
        #expect(TickerRadarGroup.make(items, by: .need, place: place).map(\.title) == ["Vale saber", "Filtradas"])
    }

    @Test func recapCountsOnlyThePeriodAndPlacesEachMessageInTime() throws {
        let items = [item("agora", from: "Codex", minutesAgo: 0), item("meio", from: "Codex", minutesAgo: 30),
                     item("antiga", from: "Claude", minutesAgo: 61)]
        let recap = TickerRecap(items, minutes: 60, now: now) { $0.text == "meio" ? .filtered : .needsYou }
        #expect(recap.lanes.map(\.title) == ["Codex"] && recap.total == 2)
        #expect(recap.counts == [.filtered: 1, .needsYou: 1])
        let marks = recap.marks(recap.lanes[0]) { _ in .goodToKnow }
        #expect(marks.map(\.position) == [1, 0.5])
        let burst = TickerRecap([item("a", from: "Codex", minutesAgo: 1), item("b", from: "Codex", minutesAgo: 2)], minutes: 60, now: now) { _ in .filtered }
        let one = burst.marks(burst.lanes[0]) { $0.text == "b" ? .needsYou : .filtered }
        #expect(one.count == 1 && one[0].items.map(\.text) == ["b", "a"])
    }

    @Test func aSuggestionComesOnceAndOnlyInTheList() {
        var layout = TickerRadarLayout()
        #expect(TickerRadarHint.pick(layout: layout, waitingAgents: 2, waiting: 3, filteredUrgent: 4) == nil)
        #expect(TickerRadarHint.pick(layout: layout, waitingAgents: 3, waiting: 4, filteredUrgent: 0)?.view == .columns)
        layout.closedHints = ["columns"]
        #expect(TickerRadarHint.pick(layout: layout, waitingAgents: 3, waiting: 4, filteredUrgent: 0)?.view == .focus)
        layout.view = .columns
        #expect(TickerRadarHint.pick(layout: layout, waitingAgents: 3, waiting: 9, filteredUrgent: 9) == nil)
    }

    @Test func olderNamesFromAgentsStillWork() {
        let names = ["inbox": TickerHUDPresentation.list, "split": .list, "board": .columns, "calm_pill": .bar, "Caminhos": .paths]
        for (name, view) in names { #expect(TickerHUDPresentation(agentName: name) == view) }
        #expect(TickerHUDPresentation(agentName: "carrossel") == nil)
    }

    @Test func pathsDrawEveryAnswerOrStayWithTheOptionsAlone() async {
        let card = TickerInteractionState(actions: [.init(id: "a", label: "Publicar"), .init(id: "b", label: "Esperar")])
        let question = item("Publicar \"agora\"?", from: "Codex", interaction: card)
        let half = TickerPathReader { _, _ in "flowchart TD\n Q{\"Publicar?\"} -->|\"Publicar\"| A[\"Vai ao ar\"]" }
        #expect(MiniBoxDiagram(mermaid: TickerPathReader.options(question))?.nodes.count == 3)
        await half.draw(question)
        #expect(half.path(for: question).source == TickerPathReader.options(question))

        let full = TickerPathReader { _, _ in
            "flowchart TD\n Q{\"Publicar?\"} -->|\"Publicar\"| A[\"Vai ao ar\"]\n Q -->|\"Esperar\"| B[\"Nada muda\"]"
        }
        await full.draw(question)
        #expect(!full.path(for: question).isFromSender && !full.isDrawing(question))

        var own = question
        own.visual = .init(diagramMermaid: "flowchart LR\nA[Teste] --> B[No ar]")
        #expect(full.path(for: own) == .init(source: "flowchart LR\nA[Teste] --> B[No ar]", isFromSender: true))
    }
}
