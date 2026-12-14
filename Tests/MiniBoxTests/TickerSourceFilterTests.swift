import SwiftUI
@testable import MiniBoxCore
import Testing
@testable import TickerTool

@MainActor
struct TickerSourceFilterTests {
    @Test func caughtUpSourceShowsExactlyItsBadge() throws {
        let suite = "minibox.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let reader = TickerReader()
        let store = TickerStore(storageURL: url)
        let hud = TickerHUDController(store: store, config: .init(defaults: defaults),
            urgency: .init(defaults: defaults), place: .main, defaults: defaults, reader: reader)
        for number in 0...6 {
            let item = try #require(store.post(text: "Atualização \(number)", source: "Norte"))
            if number == 0 { _ = store.archive(id: item.id) }
            else { reader.filterSimilar(to: item) }
        }
        #expect(hud.queue.isEmpty)
        let chip = try #require(hud.channelSummaries.first)
        hud.browse(source: chip.id)
        #expect(chip.totalCount == 6)
        #expect(hud.queue.count == chip.totalCount)
        #expect(Set(hud.queue.map(\.id)) == Set(store.activeItems.map(\.id)))
    }

    @Test func requestedReportsAndRulesOverrideNoise() async throws {
        let suite = "minibox.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let reader = TickerReader(defaults: defaults) { _, _ in
            #"{"veredito":"ruido","frase":"Revisão concluída.","motivo":"sem mudança","falta":[],"fatos":[],"trecho":""}"#
        }
        let store = TickerStore(storageURL: url)
        let hud = TickerHUDController(store: store, config: .init(defaults: defaults),
            urgency: .init(defaults: defaults), place: .main, defaults: defaults, reader: reader)
        let handler = TickerMCPHandler(store: store, config: hud.config, onSetHUDVisible: { _ in })
        let post = """
        {"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"ticker_post","arguments":{
        "text":"Relatório de entregas da semana","source":"Norte","message_type":"report",
        "full_content":"Relatório solicitado pelo usuário. As três entregas da semana foram concluídas na sexta-feira: o painel de pedidos saiu na segunda, a correção do checkout saiu na quarta e a migração do banco saiu na sexta. Nenhum incidente foi aberto, os testes passaram em todas as entregas e não há pendência que precise de decisão agora."}}}
        """
        _ = handler.handle(.init(method: "POST", path: "/mcp", headers: ["Content-Type": "application/json"], body: Data(post.utf8)))
        let report = try #require(store.activeItems.first)
        #expect(report.messageType == "report")
        let routine = try #require(store.post(text: "Revisão concluída", source: "Norte · Equipe"))
        for item in [routine, report] { reader.read(item) }
        await reader.worker?.value
        #expect(reader.placement(routine) == .filtered)
        #expect(reader.placement(report) == .goodToKnow)
        reader.setRule(.init(name: "Norte", mode: .all))
        #expect(reader.placement(routine) == .goodToKnow)
        reader.setRule(.init(name: "Norte", mode: .urgent, keywords: "lançamento"))
        let urgent = try #require(store.post(text: "Entrega bloqueada", source: "Norte", priority: .urgent))
        let topic = try #require(store.post(text: "Lançamento confirmado", source: "Norte"))
        #expect(reader.placement(routine) == .filtered)
        #expect(reader.placement(urgent) == .goodToKnow && reader.placement(topic) == .goodToKnow)
        reader.savedTopics = [.init(report)]
        let restored = TickerReader(defaults: defaults)
        #expect(restored.sourceRules == reader.sourceRules && restored.savedTopics == reader.savedTopics)
        hud.browse(lens: .requests)
        #expect(hud.queue.map(\.id) == [report.id])
        guard ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] != nil else { return }
        store.post(text: "A pista nova está pronta para testar", source: "Flow", channel: "jogo")
        store.post(text: "A versão de teste passou nas verificações", source: "Build")
        reader.setRule(.init(name: "Build", mode: .daily))
        for scale in [1.0, 1.25, 1.44] {
            hud.config.displayScale.set(readingScale: scale, density: scale == 1.44 ? .xl : .balanced, persist: false)
            let metrics = hud.config.displayScale.metrics
            let surface = TickerSurfaceView(controller: hud).environment(\.miniboxIsGlassShell, true)
                .background(MiniBoxTheme.Obsidian.canvas)
            let size = NSSize(width: 1260, height: 670)
            hud.browse()
            try await SurfacePreviewTests.write(surface, size, "radar-\(scale)")
            hud.browse(lens: .sources)
            try await SurfacePreviewTests.write(surface, size, "fontes-\(scale)")
            reader.setRule(.init(name: "Norte", mode: .automatic))
            hud.browse(source: report.sourceKey)
            try await SurfacePreviewTests.write(surface, size, "filtro-\(scale)")
            reader.setRule(.init(name: "Norte", mode: .urgent, keywords: "lançamento"))
            let editor = TickerSourceEditor(reader: reader, name: "Norte").environment(\.miniboxScale, metrics)
            try await SurfacePreviewTests.write(editor, NSSize(width: 290 * scale, height: 420 * scale), "regra-\(scale)")
        }
    }
}
