import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import PrismTool

/// Draws the Chat of the main window and the floating one with invented data. See `SurfacePreviewTests`.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] != nil))
struct ChatPreviewTests {
    private static let table = """
    A **opção A** custa menos e basta para você.

    | Critério | Opção A | Opção B |
    | --- | --- | --- |
    | Preço por mês | R$ 0 | R$ 25 |
    | Tempo para publicar | 1 min | 5 min |

    - Troque para a B só se precisar de banco de dados.
    """

    private func turn(_ prompt: String?, _ markdown: String = "", error: String? = nil, isRunning: Bool = false,
                      sources: [PrismWebSource] = [], tier: PrismTier = .quickSummary) -> PrismConversationTurn {
        PrismConversationTurn(prompt: prompt, markdown: markdown, webSources: sources, metrics: error == nil ? "Qwen · 1ª palavra em 310 ms" : nil,
                              error: error, isRunning: isRunning, tier: tier)
    }

    private func talk(_ title: String, _ turns: [PrismConversationTurn], isEphemeral: Bool = false) -> PrismCardSession {
        let session = ChatCoordinator.blank(isEphemeral: isEphemeral)
        session.setExplicitTitle(title)
        session.turns = turns
        return session
    }

    private func seed() -> [UUID] {
        let rows: [(String, String, Double, Bool)] = [
            ("Plano da mudança para a casa nova", "Quick Chat", 70, true), ("Ideias para o jardim", "Quick Chat", 0.02, false),
            ("Resumo do contrato de aluguel", "Pré-Visualização", 0.15, false), ("Receita de pão sem sova", "Quick Chat", 1, false),
            ("Trocar o óleo do carro", "Quick Chat", 1.1, false), ("Comparar três bicicletas de estrada", "Safari", 4, false),
            ("Lista para a viagem de inverno", "Notas", 6, false), ("Ideias de nome para o café", "Quick Chat", 15, false)
        ]
        return rows.map { title, app, days, isPinned in
            let date = Date.now.addingTimeInterval(-days * 86400)
            let record = PrismSessionRecord(title: title, sourceAppName: app, captureMethod: "Quick Chat", sourceText: "",
                                            turns: [turn(title, "Resposta curta.").toStoredTurn()], createdAt: date, updatedAt: date, isPinned: isPinned)
            PrismSessionStore.shared.restoreSession(record, imagePNGData: nil)
            return record.id
        }
    }

    @Test func chat() async throws {
        let ids = seed()
        defer { ids.forEach { PrismSessionStore.shared.deleteSession(id: $0) } }
        let question = "Qual hospedagem é melhor para um site pequeno?"
        let long = (1...9).map { "## Passo \($0)\n\nEscolha uma data calma, avise quem usa o sistema e guarde uma cópia antes de mexer. "
            + "Depois confira se a cópia abre em outro lugar.\n\n- Quem faz: uma pessoa só\n- Quanto tempo: perto de vinte minutos" }.joined(separator: "\n\n")
        let diagram = "Quem já tem conta só digita a senha.\n\n```mermaid\n\(MiniBoxDiagramTests.login)\n```"
        let plan = turn("Escreva o plano completo da mudança de servidor", long, tier: .agentAction)
        let drawn = turn("Desenhe como funciona a entrada no app", diagram, tier: .visualCanvas)
        let sources = [PrismWebSource(title: "Preços", url: "https://example.com/a"), PrismWebSource(title: "Guia", url: "https://docs.example.org/b")]
        let screens: [(String, PrismCardSession)] = [
            ("1-vazio", ChatCoordinator.blank()),
            ("2-conversa", talk("Onde hospedar o site", [turn(question, "Use hospedagem estática. É grátis e não cai."),
                                                         turn("Compare duas opções em uma tabela", Self.table, sources: sources)])),
            ("3-longa", talk("Mudança de servidor", [turn("Por onde eu começo?", "Comece pela cópia de segurança."), plan])),
            ("4-diagrama", talk("Como a entrada no app funciona", [drawn])),
            ("5-documento", talk("Mudança de servidor", [plan])),
            ("6-anonima", talk("", [turn(question, "Use hospedagem estática. É grátis e não cai.")], isEphemeral: true)),
            ("7-erro", talk("Onde hospedar o site", [turn(question, error: "O servidor não respondeu em 30 segundos. A pergunta está guardada.")])),
            ("8-respondendo", talk("Onde hospedar o site", [turn(question, isRunning: true)]))
        ]
        for (name, text) in [("100", 1.0), ("125", 1.25), ("144", 1.44)] {
            let suite = "minibox.test.preview.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let scale = MiniBoxDisplayScale(defaults: defaults)
            scale.set(readingScale: text, density: .balanced, persist: false)
            for (label, session) in screens {
                if label == "4-diagrama" { session.studioID = .init(turn: drawn.id, index: 1) }
                if label == "5-documento" { session.studioID = .document(plan.id) }
                session.persistToStore()
                defer { PrismSessionStore.shared.deleteSession(id: session.sessionID) }
                let desk = ChatCoordinator()
                desk.speak = { _, _, _ in }
                desk.main.showsList = true
                desk.show(session, in: desk.main)
                let home = ChatHome(chat: desk, onFloat: {}).environment(\.miniboxScale, scale.metrics)
                try await SurfacePreviewTests.write(home, NSSize(width: 1280, height: 820), "chat-\(name)-\(label)")
                try await SurfacePreviewTests.write(home, NSSize(width: 860, height: 590), "chat-\(name)-\(label)-minimo")
                guard ["1-vazio", "2-conversa", "4-diagrama", "6-anonima"].contains(label) else { continue }
                let panel = ChatCoordinator()
                panel.speak = { _, _, _ in }
                let window = panel.openFloating(with: session)
                let card = ChatView(chat: panel, window: window, onMove: {}).environment(\.miniboxScale, scale.metrics)
                try await SurfacePreviewTests.write(card, NSSize(width: 820, height: 620), "flutuante-\(name)-\(label)")
                if label == "2-conversa" {
                    window.isDrawerOpen = true
                    try await SurfacePreviewTests.write(card, NSSize(width: 620, height: 620), "flutuante-\(name)-\(label)-lista")
                }
            }
        }
    }

    @Test func details() async throws {
        let ids = seed()
        defer { ids.forEach { PrismSessionStore.shared.deleteSession(id: $0) } }
        let suite = "minibox.test.preview.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let scale = MiniBoxDisplayScale(defaults: defaults)
        scale.set(readingScale: 1.25, density: .balanced, persist: false)
        let desk = ChatCoordinator()
        desk.main.showsList = true
        let home = ChatHome(chat: desk, onFloat: {}).environment(\.miniboxScale, scale.metrics)
        let size = NSSize(width: 1180, height: 760)

        let shared = talk("Onde hospedar o site", [turn("Compare duas opções em uma tabela", Self.table)])
        desk.show(shared, in: desk.main)
        _ = desk.openFloating(with: shared)
        try await SurfacePreviewTests.write(home, size, "detalhe-1-aberta-na-flutuante")
        desk.closeFloating()
        desk.delete(ids[1])
        try await SurfacePreviewTests.write(home, size, "detalhe-2-desfazer")
        desk.main.query = "viagem"
        try await SurfacePreviewTests.write(home, size, "detalhe-3-busca")
        desk.main.query = ""
        desk.main.showModelSwitcherPopover = true
        try await SurfacePreviewTests.write(home, size, "detalhe-4-modelos")
        let shortcuts = PrismShortcutsHelperPopover(window: desk.main).environment(\.miniboxScale, scale.metrics)
        try await SurfacePreviewTests.write(shortcuts, NSSize(width: 460, height: 900), "detalhe-5-atalhos")
    }
}
