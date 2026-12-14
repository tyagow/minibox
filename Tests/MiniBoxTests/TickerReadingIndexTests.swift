import Foundation
import Testing
@testable import TickerTool

@MainActor
struct TickerReadingIndexTests {
    @Test func chaptersKeepRowAddressesAndIgnoreFencedHeadings() throws {
        let body = TickerReportTests.report + "\n\n## Registro\n```log\n# ainda é código\n"
            + String(repeating: "INFO ok\n", count: 300) + "ERROR conexão\n```\n## Mudança\n```diff\n-antigo\n+novo\n```"
        let index = TickerReadingIndex(body)
        #expect(index.chapters.count == 8)
        #expect(index.chapters[4].hint == "tabela · 6 linhas")
        let log = index.chapters[6]
        #expect(log.hint == "log · 302 linhas")
        #expect(index.markdown(log, full: false).contains("ERROR conexão"))
        #expect(!index.markdown(log, full: false).contains("# ainda é código"))
        #expect(index.chapters.last?.hint == "diff · 2 linhas")
        let row = try #require(index.lines.firstIndex { $0.contains("Instalar pelo cabo") })
        let raw = """
        [{"line":\(row),"quote":"Instalar pelo cabo","text":"Instale pelo cabo."},
         {"line":\(row-1),"quote":"Instalar pelo cabo","text":"Linha errada"},
         {"line":\(row),"quote":"Instalar pelo cabo","text":"Custa 500"},
         {"line":\(row),"quote":"Instalar pelo cabo","text":"Instale.","why":"Leva 10 minutos."},
         {"line":\(row),"quote":"Trecho inventado","text":"Sem origem"}]
        """
        let points = index.verified(raw, in: index.packets()[0])
        #expect(points.map(\.line) == [row])
        let table = try #require(index.chapter(at: row))
        let passage = index.passage(row, in: table)
        #expect(table.title == "Instalação" && passage.contains("Como fazer"))
        #expect(passage.contains("Instalar pelo cabo") && !passage.contains("Conectar o telefone"))
    }

    @Test func technicalLinesStayInTheProof() {
        let index = TickerReadingIndex("```diff\n- let timeout = 3\n+ let timeout = 12\n```")
        let chapter = index.chapters[0]
        let raw = #"[{"line":1,"quote":"let timeout = 3","text":"- let timeout = 3"}]"#
        let points = index.points(index.verified(raw, in: index.packets()[0]))
        #expect(points.map(\.text) == ["O valor configurado passou de 3 para 12."])
        #expect(index.preview(chapter, ai: nil, excluding: points).isEmpty)
        #expect(index.sample(chapter).contains("- let timeout = 3\n+ let timeout = 12"))
        let log = TickerReadingIndex("ERROR: conexão perdida")
        #expect(log.points([]).first?.text == "O registro aponta uma falha nesta etapa.")
    }

    @Test func versionAndModeSurviveRestart() async throws {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let reader = TickerReader(cacheURL: cache)
        var item = TickerItem(text: "Entrega", fullContent: "## Testes\nPassaram\n## Risco\nAtraso", source: "A", messageType: "report", dedupeKey: "entrega")
        reader.select(.guided, for: item)
        reader.visit(item, chapter: 0)
        reader.visit(item, chapter: 1)
        await reader.cacheWrite?.value
        let restored = TickerReader(cacheURL: cache)
        #expect(restored.mode(item) == .guided && restored.progress(item).cursor == 1)
        #expect(restored.mode(.init(text: "Outro", source: "B", messageType: "report")) == .summary)
        #expect(restored.mode(.init(text: "Outro", source: "A", messageType: "note")) == .summary)
        var pending = item
        pending.interaction = .init(actions: [.init(id: "ok", label: "Aceitar")])
        restored.select(.decision, for: pending)
        #expect(restored.mode(pending) == .decision && restored.mode(item) == .summary)
        let note = TickerItem(text: "Concluído", source: "A", messageType: "report")
        #expect(!TickerReadingMode.allCases.contains { $0.available(for: note) })
        item.fullContent = "## Testes\nPassaram\n## Risco\nNovo prazo"
        restored.visit(item)
        let progress = restored.progress(item)
        #expect(progress.seen == [progress.chapters[0]] && progress.changed == [progress.chapters[1]])
        restored.visit(item, chapter: 1)
        #expect(restored.progress(item).changed.isEmpty)
    }

    @Test func openItemOvertakesIdleWork() async {
        let gate = TickerLocalInferenceGate()
        var order = [String](), enqueued = 0
        await gate.withPermit {
            Task { enqueued += 1; await gate.withPermit(priority: .idle) { order.append("idle") } }
            while enqueued < 1 { await Task.yield() }
            Task { enqueued += 1; await gate.withPermit(priority: .open) { order.append("open") } }
            while enqueued < 2 { await Task.yield() }
        }
        await gate.withPermit(priority: .idle) {}
        #expect(order == ["open", "idle"])
    }

    @Test func boundedMapReductionAndCitedQuestion() async throws {
        let item = TickerItem(text: "Relatório", fullContent: String(repeating: "a", count: 30_000) +
            "\n## Prazos\nAssinatura expira amanhã\n" + String(repeating: "ç", count: 17_000) + "\nTudo certo")
        let reader = TickerReader { system, prompt in
            #expect(system.utf8.count + prompt.utf8.count <= TickerReadingIndex.budget)
            if system.contains(TickerReadingIndex.reduce) {
                return #"[{"line":2,"quote":"expira amanhã","text":"Renove amanhã."}]"#
            }
            if prompt.contains("expira amanhã") {
                return #"[{"line":2,"quote":"expira amanhã","text":"Expira amanhã.","detail":"O prazo termina amanhã.","why":"Planeje a renovação."}]"#
            }
            return prompt.contains("Tudo certo") ? #"[{"line":4,"quote":"Tudo certo","text":"Sem erros."}]"# : "[]"
        }
        let packets = reader.index(item).packets()
        #expect(packets.count > 5 && packets.last?.contains("Tudo certo") == true)
        await reader.prepare(item)
        #expect(reader.guide(item).points.first?.text == "Renove amanhã.")
        let index = reader.index(item)
        let step = index.explanation(index.chapters[1], ai: reader.guide(item).summaries[1])
        #expect(step.body.contains("O prazo termina amanhã.") && step.why == "Planeje a renovação.")
        await reader.ask("Quando a assinatura expira?", about: item)?.value
        #expect(reader.guide(item).answers.values.first?.line == 2)
    }

    @Test func unavailableModelKeepsTheWholeExtract() async {
        let item = TickerItem(text: "Teste", fullContent: TickerReportTests.report)
        let reader = TickerReader(timeout: .milliseconds(10)) { _, _ in
            try? await Task.sleep(for: .seconds(10))
            return nil
        }
        let before = reader.index(item).essentials
        await reader.prepare(item)
        #expect(before.count == 3 && before == reader.index(item).essentials)
        #expect(reader.preparing.isEmpty && reader.guide(item).points.isEmpty)
    }
}
