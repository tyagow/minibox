import Foundation
@testable import MiniBoxCore
import Testing
@testable import TickerTool

@MainActor @Suite("Radar adaptive filter: learns from use and personal rules", .serialized)
struct RadarAdaptiveFilterTests {
    private func tempFile(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox.test.filter.\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(name)
    }

    @Test("Personal rules extend the private reading prompt without altering the base when empty")
    func promptIncludesRules() {
        #expect(MiniBoxReading.instructions(with: []) == MiniBoxReading.instructions)
        let rules = [
            MiniBoxFilterRule(kind: .hide, text: "Resumos sem mudança do monitoramento"),
            MiniBoxFilterRule(kind: .show, text: "Avisos de publicação em produção")
        ]
        let prompt = MiniBoxReading.instructions(with: rules)
        #expect(prompt.contains("REGRAS PESSOAIS DO USUÁRIO"))
        #expect(prompt.contains("FILTRAR COMO RUÍDO"))
        #expect(prompt.contains("Resumos sem mudança do monitoramento"))
        #expect(prompt.contains("SEMPRE MOSTRAR"))
        #expect(prompt.contains("Avisos de publicação em produção"))
    }

    @Test("Rescuing a filtered item learns a visible removable show rule and persists across restart")
    func rescueLearnsAndPersists() async throws {
        let file = tempFile("readings.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = TickerStore(storageURL: file.deletingLastPathComponent().appendingPathComponent("board.json"))
        let item = try #require(store.post(text: "Deploy finalizado em staging", source: "Codex", channel: "deploy"))

        let reader = TickerReader(cacheURL: file) { _, _ in
            #"{"veredito":"ruido","frase":"Deploy de rotina","motivo":"rotina","falta":[],"fatos":[],"trecho":"Deploy finalizado em staging"}"#
        }
        reader.read(item)
        await reader.worker?.value
        #expect(reader.placement(item) == .filtered)

        reader.setRescued(true, item)
        #expect(reader.placement(item) == .goodToKnow)
        #expect(reader.rules.count == 1)
        #expect(reader.rules[0].kind == .show)
        #expect(reader.rules[0].origin == .learned)
        #expect(reader.filterStats.rescuedCount == 1)

        // Persists across restart and remains removable
        await reader.cacheWrite?.value
        let reloaded = TickerReader(cacheURL: file)
        let cacheBytes = (try? Data(contentsOf: file))?.count ?? -1
        #expect(reloaded.rules.count == 1, "cache file bytes: \(cacheBytes)")
        #expect(reloaded.isRescued(item))
        // A missing rule must fail this test, not crash the whole run.
        let learned = try #require(reloaded.rules.first)
        let removed = reloaded.removeRule(id: learned.id)
        #expect(removed != nil)
        #expect(reloaded.rules.isEmpty)
    }

    @Test("Three unread archives learn a hide rule, and no rule ever hides an open decision")
    func unreadArchivesLearnAndNeverHideDecisions() throws {
        let file = tempFile("readings.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = TickerStore(storageURL: file.deletingLastPathComponent().appendingPathComponent("board.json"))
        let reader = TickerReader(cacheURL: file)

        for i in 1...3 {
            let update = try #require(store.post(text: "Heartbeat \(i) tudo normal", source: "Monitor", channel: "ops"))
            reader.recordArchived(update, wasRead: false)
        }
        #expect(reader.rules.count == 1)
        #expect(reader.rules[0].kind == .hide)
        #expect(reader.rules[0].origin == .learned)

        // Open decision from the exact same source/channel still stays .needsYou
        let decision = try #require(store.post(
            text: "Aprovar bloqueio de IP suspeito?",
            source: "Monitor",
            channel: "ops",
            interaction: TickerInteractionState(actions: [.init(id: "ok", label: "Bloquear")])
        ))
        #expect(reader.placement(decision) == .needsYou)
    }

    @Test("Filter similar creates a manual rule and moves the update to filtered")
    func filterSimilarMovesItem() throws {
        let file = tempFile("readings.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = TickerStore(storageURL: file.deletingLastPathComponent().appendingPathComponent("board.json"))
        let item = try #require(store.post(text: "Resumo automático de 15 minutos", source: "OpsBot", channel: "status"))
        let reader = TickerReader(cacheURL: file)
        #expect(reader.placement(item) == .goodToKnow)

        let rule = reader.filterSimilar(to: item)
        #expect(rule.kind == .hide)
        #expect(rule.origin == .manual)
        #expect(reader.placement(item) == .filtered)
    }

    @Test("Voice and typed filter rules parse, apply to the reader, and revert cleanly on undo")
    func voiceFilterRuleCommandAndUndo() throws {
        let hideCmd = try #require(TickerHUDCommand.parse("filtrar resumos de rotina do servidor", currentScale: 1.0))
        #expect(hideCmd.filterRuleKind == .hide)
        #expect(hideCmd.filterRuleText == "resumos de rotina do servidor")

        let showCmd = try #require(TickerHUDCommand.parse("sempre mostrar alertas de publicação", currentScale: 1.0))
        #expect(showCmd.filterRuleKind == .show)
        #expect(showCmd.filterRuleText == "alertas de publicação")

        // Bare short phrases do not steal normal questions
        #expect(TickerHUDCommand.parse("filtrar ok", currentScale: 1.0) == nil)

        let suite = "minibox.test.filtercmd.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TickerStore(storageURL: tempFile("board.json"))
        let reader = TickerReader()
        let hud = TickerHUDController(store: store, config: TickerConfigStore(defaults: defaults),
                                      urgency: TickerUrgencyStore(defaults: defaults), place: .main, defaults: defaults, reader: reader)
        hud.applyCommand(hideCmd)
        #expect(reader.rules.count == 1)
        #expect(reader.rules[0].text == "resumos de rotina do servidor")
        hud.undoCommand()
        #expect(reader.rules.isEmpty)
    }

    @Test("Filter usefulness stats compute out-of-10 score after 5 shown items")
    func usefulnessStatsCalculation() {
        var stats = MiniBoxFilterStats()
        #expect(stats.usedOutOfTen == nil)
        let ids = (0..<10).map { _ in UUID() }
        for id in ids { stats.recordShown(id) }
        for id in ids.prefix(7) { stats.recordUsed(id) }
        #expect(stats.usedOutOfTen == 7.0)
        #expect(stats.summarySentence.contains("7,0 de cada 10"))
    }
}
