import XCTest
@testable import MiniBoxMobile

/// Puts the simulator app in the state the real iPhone reaches: paired, Mac unreachable, and a cached board
/// with agent text as agents really write it (Markdown reports in `details`, long headlines).
///
/// Skipped in normal runs. To seed, then launch the app without -VetoFixtures:
///   TEST_RUNNER_W10X_SEED=offline xcodebuild … -only-testing:MiniBoxMobileTests/MobileRealStateSeed test
///   TEST_RUNNER_W10X_SEED=empty   … (paired, Mac unreachable, empty board)
///   TEST_RUNNER_W10X_SEED=clear   … (removes the pairing and the cache)
/// The origin uses the reserved `.invalid` TLD, so no request ever leaves the simulator.
final class MobileRealStateSeed: XCTestCase {
    func testSeed() async throws {
        let mode = ProcessInfo.processInfo.environment["W10X_SEED"] ?? ""
        try XCTSkipIf(mode.isEmpty, "Set TEST_RUNNER_W10X_SEED=offline|clear to seed the simulator")
        let keychain = MobileKeychain()
        let store = try MobileProtectedStore()
        try? keychain.deleteAll()
        await store.wipe()
        guard mode == "offline" || mode == "empty" else { return }

        let origin = URL(string: "https://veto-mac.invalid")!
        try keychain.savePairing(MobileHubPairing(origin: origin, hubID: "hub-seed", hubName: "MacBook do Tiago",
                                                  deviceID: "device-seed", pairedAt: .now, expiresAt: nil,
                                                  grantedScopes: MobileScope.allCases.map(\.rawValue)),
                                 bearer: "seed-bearer")
        var (board, evidence) = Self.realBoard()
        if mode == "empty" {
            board = MobileBoard(active: [], archived: [], activeAgents: 0, serverTime: board.serverTime, cursor: "seed-empty")
            evidence = []
        }
        let fresh = try MobileProtectedStore()
        try await fresh.saveSnapshot(board)
        for item in evidence { try await fresh.saveEvidence(item) }
    }

    static func realBoard() -> (MobileBoard, [MobileEvidence]) {
        let now = Date()
        var cards: [MobileRadarCard] = []
        var bodies: [MobileEvidence] = []
        func add(_ source: String, _ title: String, details: String?, actions: [String] = [], minutesAgo: Double,
                 read: Bool = false, conversation: [MobileConversationLine] = []) {
            let id = UUID()
            let body = details ?? title
            let digest = MobileDigest.sha256Hex(Data(body.utf8))
            let date = now.addingTimeInterval(-minutesAgo * 60)
            let choices = actions.enumerated().map { index, label in
                MobileRadarAction(id: "a\(index)", label: label, role: index == 0 ? .primary : .secondary,
                                  requiresHold: false, requiresEvidence: false, requiresInput: false)
            }
            cards.append(MobileRadarCard(id: id, revision: "r1", source: source, title: title, summary: details,
                createdAt: date, updatedAt: date, isPendingDecision: !actions.isEmpty,
                interactionID: actions.isEmpty ? nil : "int-\(id)", roundID: actions.isEmpty ? nil : "round-\(id)",
                expiresAt: nil, actions: choices, bodyDigest: digest, decisionSheet: nil, visualMock: nil,
                receiptPhase: nil, canArchive: actions.isEmpty, isArchived: false, isRead: read))
            bodies.append(MobileEvidence(itemID: id, revision: "r1", digest: digest, body: body, sourceLabel: source,
                                         capturedAt: date, conversation: conversation))
        }
        add("Claude Code", "Publicar a versão 2.4 agora?", details: MobileTextDensityTests.agentReport,
            actions: ["Publicar", "Esperar"], minutesAgo: 3, conversation: [
                .init(id: "p1", role: "post", author: "Claude Code", text: """
                    ## Pronto para publicar
                    **Tudo verde.** Rodei `swift test` (212/212) e o `ai-verify.sh` passou. Detalhes:
                    - build `v2.4.0-rc3` assinado
                    - changelog em `docs/CHANGELOG.md`
                    Quer que eu publique agora ou prefere esperar o QA?
                    """, timestamp: now),
                .init(id: "a1", role: "answer", author: "Sua IA", text: """
                    **Recomendação:** publicar. O risco é *baixo* porque:
                    1. todos os testes passaram;
                    2. existe rollback de 1 clique.
                    > Atenção: avise o suporte antes.
                    """, timestamp: now)
            ])
        add("Codex", "Migração do banco concluída em staging; confirmar a execução em produção hoje à noite às 23h com janela de manutenção de 15 minutos?",
            details: """
            Resumo: a migração `0042_orders_split` rodou em staging em 4m12s sem erros. **Antes de produção** preciso que você confirme:
            1. a janela das 23h (15 min de manutenção);
            2. que o backup completo de ontem (02:00) é suficiente — ele tem 38 GB e o restore leva ~40 min;
            3. se aviso o time de suporte no #ops.

            Logs completos: `/var/log/migrate/0042.log`. Métricas de staging: p95 subiu de 120 ms para 135 ms durante a migração e voltou ao normal em 2 minutos.
            """, actions: ["Confirmar", "Adiar", "Responder"], minutesAgo: 12)
        add("Gemini", "Relatório semanal de custos de IA", details: """
            # Custos de IA — semana 50
            | Provedor | Gasto | Δ |
            |---|---|---|
            | Anthropic | US$ 412 | +38% |
            | OpenAI | US$ 96 | -4% |
            **Total: US$ 508 (+40%).** O aumento veio de 3 execuções longas do agente de testes na terça.
            """, minutesAgo: 40)
        add("Estúdio", "Render das 4 capas pronto", details: "Pronto.", minutesAgo: 55)
        add("Claude Code", "Sessão encerrada: 14 arquivos alterados, 3 commits, nenhum teste falhando, PR #212 aberto aguardando revisão do Luiz.",
            details: nil, minutesAgo: 90, read: true)
        add("Codex", "Heartbeat", details: "ok", minutesAgo: 120, read: true)
        let board = MobileBoard(active: cards, archived: [], activeAgents: 3,
                                serverTime: now.addingTimeInterval(-6 * 3600), cursor: "seed-cursor")
        return (board, bodies)
    }
}
