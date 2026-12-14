import Foundation
import MiniBoxCore
import Testing
@testable import TickerTool

@MainActor
struct TickerStoryAndPlayheadTests {
    @Test func groupingBranchesAndReopenedBaseline() async throws {
        let suite = "minibox.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = TickerStoryController(defaults: defaults)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let updates = (0..<3).map { i in
            TickerItem(text: "Fila estável", details: "inc_XYZ", fullContent: "entity:Queue.9",
                       dedupeKey: "Batch-A", createdAt: start.addingTimeInterval(Double(i)))
        }
        await controller.update(updates)
        let story = try #require(controller.story(for: updates[0].id))
        #expect(controller.foldedNoiseBadge(for: updates[1].id) == "×3")
        #expect(Set(story.anchors.map(\.rawToken)).isSuperset(of: ["inc_XYZ", "entity:Queue.9", "Batch-A"]))
        #expect(controller.rows(updates).count == 1)
        controller.storyGroupingEnabled = false
        #expect(controller.rows(updates).count == 3)
        #expect(controller.baselineDiff(for: story.id) == nil)
        controller.markSeen(story)

        let reopened = TickerStoryController(defaults: defaults)
        #expect(!reopened.storyGroupingEnabled)
        let decisions = ["Pausar?", "Retomar?"].map { title in
            TickerItem(text: title, details: "inc_XYZ", createdAt: start.addingTimeInterval(4),
                       interaction: .init(actions: [.init(id: "yes", label: "Sim")]))
        }
        await reopened.update(updates + decisions)
        let branches = reopened.pendingBranches(for: story.id)
        #expect(Set(branches.map(\.eventID)) == Set(decisions.map { $0.id.uuidString }))
        let diff = try #require(reopened.baselineDiff(for: story.id))
        #expect(diff.lastSeenRevision == story.currentRevision)
        #expect(Set(diff.addedLines) == ["Pausar?", "Retomar?"])
        #expect(diff.newDecisionBranches.count == 2)
        reopened.markSeen(try #require(reopened.story(for: decisions[0].id)))
        #expect(reopened.baselineDiff(for: story.id)?.hasMaterialChange == false)
    }

    @Test func viewingAPendingDecisionDoesNotAdvanceItsContentRevision() async throws {
        let suite = "minibox.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var item = TickerItem(text: "inc_alpha org/app#1", details: "Approve?",
                              interaction: .init(actions: [.init(id: "yes", label: "Sim")]))
        let controller = TickerStoryController(defaults: defaults)
        await controller.update([item])
        let original = try #require(controller.story(for: item.id))
        controller.markSeen(original)

        item.updatedAt.addTimeInterval(60)
        item.isRead = true
        let reopened = TickerStoryController(defaults: defaults)
        await reopened.update([item])
        #expect(reopened.story(for: item.id)?.currentRevision == original.currentRevision)
        #expect(reopened.baselineDiff(for: original.id)?.hasMaterialChange == false)
        item.fullContent = "New evidence."
        await reopened.update([item])
        #expect(reopened.baselineDiff(for: original.id)?.addedLines.contains("New evidence.") == true)
    }

    @Test func literalSentencesAndHover() async throws {
        let raw = "🟢 Serviço normal. Fila vazia!\n| --- | --- |\nVersão 1.2.3 estável.\nFila vazia!"
        let segments = SentencePlayheadExtractor.extract(title: "Título", summary: "Inferência", details: nil, fullContent: raw)
        #expect(segments.map(\.sentence) == ["🟢 Serviço normal.", "Fila vazia!", "Versão 1.2.3 estável.", "Fila vazia!"])
        for segment in segments {
            #expect((raw as NSString).substring(with: segment.proof.range) == segment.sentence)
        }
        let first = try #require(segments.first?.proof)
        let last = try #require(segments.last?.proof)
        var emitted: [SentenceProofAnchor] = []
        let hover = SentenceProofHover()
        let start = ContinuousClock.now
        func record(_ anchor: SentenceProofAnchor?) {
            if let anchor {
                #expect(start.duration(to: .now) >= .milliseconds(180))
                emitted.append(anchor)
            }
        }
        hover.move(to: first, emit: record)
        hover.move(to: nil, emit: record)
        hover.move(to: last, emit: record)
        await hover.task?.value
        #expect(emitted == [last])
    }

    @Test func narrowRadar() {
        #expect(TickerHUDController.minimumSize(.init(text: 1)).width == 360)
        #expect(TickerHUDController.minimumSize(.init(text: 1.44, density: .xl)).width == 520)
        #expect(TickerRadarChrome.compactStatus(1) == "1 precisa")
        #expect(TickerRadarChrome.compactStatus(2) == "2 precisam")
        #expect(Set(["Claude Code", "Codex", "Gemini"].map(TickerAIChannelTabs.symbol(for:))).count == 3)
    }
}
