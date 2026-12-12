import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// Draws the real windows to PNG files with invented data: `MINIBOX_PREVIEW_DIR=/tmp/x ./scripts/test.sh --filter SurfacePreview`.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] != nil))
struct SurfacePreviewTests {
    static func write(_ view: some View, _ size: NSSize, _ name: String) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        MiniBoxWindowDragInstaller.install(on: window)
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
        window.contentView = nil
        window.close()
    }

    private nonisolated static func answer(_ verdict: String, _ sentence: String, _ reason: String,
                                           missing: [String] = [], facts: [(String, String)] = [], quote: String = "") -> String {
        let list = facts.map { #"{"nome":"\#($0.0)","valor":"\#($0.1)"}"# }.joined(separator: ",")
        let gaps = missing.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"\#(reason)","falta":[\#(gaps)],"fatos":[\#(list)],"trecho":"\#(quote)"}"#
    }

    @Test func ticker() async throws {
        let readings: [(String, String)] = [
            ("Publicar a versão", Self.answer("precisa", "Corrige a perda de rascunhos. Os 212 testes passaram e dá para desfazer em 1 clique.", "espera você",
                facts: [("Testes", "212/212"), ("Desfazer", "1 clique"), ("Usuários afetados", "38")],
                quote: "A correção resolve a perda de rascunhos relatada por 38 usuários.")),
            ("Apagar a tabela", Self.answer("precisa", "Quer apagar dados de clientes e não diz se há cópia.", "espera você",
                                            missing: ["se existe cópia", "quantos clientes", "como desfazer"])),
            ("gasto", Self.answer("saber", "O gasto com IA subiu 40% esta semana, por causa dos testes noturnos.", "gasto mudou")),
            ("Teste de login", Self.answer("saber", "Um teste de login foi desligado para o resto passar.", "teste desligado"))
        ]
        for (name, text, density) in [("125", 1.25, MiniBoxVisualDensity.balanced), ("144xl", 1.44, .xl)] {
            let suite = "minibox.test.preview.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
            defer {
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: url)
            }
            let reader = TickerReader { _, prompt in
                readings.first { prompt.contains($0.0) }?.1 ?? Self.answer("ruido", "Rotina sem novidade.", "rotina")
            }
            let hud = TickerHUDController(store: TickerStore(storageURL: url), config: .init(defaults: defaults),
                                          bus: .init(defaults: defaults), urgency: .init(defaults: defaults), defaults: defaults, reader: reader)
            hud.config.displayScale.set(readingScale: text, density: density, persist: false)
            let store = hud.store
            let yes = TickerCardAction(id: "yes", label: "Publicar", style: .primary), no = TickerCardAction(id: "no", label: "Esperar")
            for text in ["Comecei a tarefa de revisão", "Terminei sem problemas", "[BREAKING] Ataque bloqueado pelo WAF"] {
                store.post(text: text, source: "Codex", priority: text.contains("BREAKING") ? .breaking : .normal)
            }
            store.post(text: "Relatório semanal de gasto", fullContent: "gasto subiu 40%", source: "Gemini")
            store.post(text: "Teste de login pulado no CI", fullContent: "skip", source: "Antigravity")
            let bare = try #require(store.post(text: "Apagar a tabela antiga de clientes?", source: "Codex", priority: .urgent,
                                               interaction: .init(actions: [.init(id: "approve", label: "Apagar", style: .destructive), no])))
            let full = try #require(store.post(text: "Publicar a versão 2.4 agora?", fullContent: """
            A correção resolve a perda de rascunhos relatada por 38 usuários.
            Testes: 212/212
            | Etapa | Resultado |
            | --- | --- |
            | Canário 10% | sem erros |
            | Banco | sem mudança |
            Para desfazer: 1 clique no painel.
            """, source: "Claude Code", interaction: .init(actions: [yes, no])))
            for item in store.activeItems { _ = await reader.waitForReading(item, seconds: 5) }

            let surface = TickerSurfaceView(controller: hud, floating: true)
            let boost = min(1.38, 1 + (text - 1) * 0.85)
            let narrow = NSSize(width: (460 * boost).rounded(), height: (560 * boost).rounded())
            try await Self.write(surface, NSSize(width: 920, height: density == .xl ? 63 : 56), "ticker-\(name)-1-barra")
            try await Self.write(surface, narrow, "ticker-\(name)-2-inbox")
            hud.showFiltered = true
            try await Self.write(surface, narrow, "ticker-\(name)-3-filtradas")
            hud.showFiltered = false
            hud.open(full)
            try await Self.write(surface, narrow, "ticker-\(name)-4-decisao")
            try await Self.write(surface, NSSize(width: 1180, height: 760), "ticker-\(name)-5-lado-a-lado")
            hud.open(bare)
            try await Self.write(surface, narrow, "ticker-\(name)-6-sem-contexto")
            _ = hud.askForContext(bare)
            try await Self.write(surface, narrow, "ticker-\(name)-7-recibo")
            hud.closeDetail()
        }
    }
}
