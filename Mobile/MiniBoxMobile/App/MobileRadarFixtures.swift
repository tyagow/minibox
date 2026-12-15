#if DEBUG
import Foundation

/// Launch with -VetoFixtures and optionally -VetoScreen card|update|decide|pair|focus. Pass -veto.radar.filtered YES for expanded.
enum MobileRadarFixtures {
    static let screen = UserDefaults.standard.string(forKey: "VetoScreen") ?? "list"

    static func make() -> (MobileBoard, [UUID: MobileEvidence]) {
        let now = Date()
        var cards: [MobileRadarCard] = []
        var evidence: [UUID: MobileEvidence] = [:]
        func add(_ source: String, _ title: String, _ summary: String? = nil,
                 actions: [String] = [], read: Bool = false, body: String = "",
                 conversation: [MobileConversationLine] = [], comment: Bool = false,
                 round: String? = nil, expired: Bool = false) {
            let id = UUID()
            let pending = !actions.isEmpty || comment
            let updated = now.addingTimeInterval(-Double(cards.count))
            let content = [summary, body].compactMap { $0 }.joined(separator: "\n")
            let digest = MobileDigest.sha256Hex(Data(content.utf8))
            var choices = actions.enumerated().map { index, label in
                MobileRadarAction(id: String(index), label: label, role: index == 0 && actions.count > 1 ? .primary : .secondary,
                                  requiresHold: label == "Publicar", requiresEvidence: false,
                                  requiresInput: actions.count == 1 && !comment)
            }
            if comment {
                choices.append(MobileRadarAction(id: "need_more_context", label: "Comentar", role: .secondary,
                                                 requiresHold: false, requiresEvidence: false, requiresInput: true))
            }
            let question = round != nil || pending
            cards.append(MobileRadarCard(id: id, revision: "1", source: source, title: title, summary: summary,
                createdAt: updated, updatedAt: updated, isPendingDecision: pending && round == nil,
                interactionID: question ? id.uuidString : nil, roundID: nil,
                expiresAt: expired ? now.addingTimeInterval(-300) : nil, actions: round == nil ? choices : [],
                bodyDigest: digest, decisionSheet: nil, visualMock: nil, receiptPhase: nil,
                canArchive: true, isArchived: false, isRead: read, roundStatus: round))
            evidence[id] = MobileEvidence(itemID: id, revision: "1", digest: digest, body: content,
                sourceLabel: source, capturedAt: updated, conversation: conversation)
        }
        // The decision band with 2, 4 and 6 choices plus Comentar, and the two cards that only offer Arquivar.
        let bandScreens: [String: [String]] = [
            "actions2": ["Publicar", "Esperar"],
            "actions4": ["Publicar agora", "Esperar", "Adiar 1 dia", "Cancelar"],
            "actions6": ["Publicar agora", "Esperar", "Adiar 1 dia", "Só para a equipe", "Dividir em duas", "Cancelar"]
        ]
        if let labels = bandScreens[screen] {
            add("Claude Code", "Publicar a versão 2.4 agora?", """
                O salvamento automático passou nos testes e já protege os rascunhos de 38 pessoas.
                Testes: 212/212 · Reversão: 1 clique · Pessoas: 38
                """, actions: labels, comment: true)
            return (MobileBoard(active: cards, archived: [], activeAgents: 1, serverTime: now, cursor: "preview"), evidence)
        }
        if screen == "comment" {
            add("Codex", "Renomear a pasta de fotos de teste?", "A pasta tem 120 fotos inventadas para a demonstração.",
                actions: ["Renomear", "Manter"], comment: true)
            return (MobileBoard(active: cards, archived: [], activeAgents: 1, serverTime: now, cursor: "preview"), evidence)
        }
        if screen == "expired" {
            add("Codex", "Publicar a galeria de teste ontem?", "A janela para responder terminou há 5 minutos.",
                actions: ["Publicar", "Esperar"], expired: true)
            return (MobileBoard(active: cards, archived: [], activeAgents: 1, serverTime: now, cursor: "preview"), evidence)
        }
        if screen == "noOptions" {
            add("Gemini", "Escolher o nome do álbum de teste?", "O agente enviou a pergunta sem nenhuma opção.",
                round: "pending")
            return (MobileBoard(active: cards, archived: [], activeAgents: 1, serverTime: now, cursor: "preview"), evidence)
        }
        if screen == "fourActions" {
            add("Estúdio", "Qual capa usar no app de teste?", "Escolha uma das opções.",
                actions: ["Praia", "Serra", "Campo", "Outra capa"])
        }
        if screen == "thread" {
            let turns = ["Já posso revisar?", "Sim, as fotos estão prontas.", "E as legendas?",
                         "Também estão prontas.", "Qual é o próximo passo?", "Revise o álbum antes de publicar."]
            add("Estúdio", "A galeria de teste está pronta.", "As fotos já estão na ordem escolhida.",
                conversation: turns.enumerated().map { index, text in
                    let question = index.isMultiple(of: 2)
                    return .init(id: String(index), role: question ? "question" : "answer",
                                 author: question ? "Você" : "Sua IA", text: text, timestamp: now)
                })
            return (MobileBoard(active: cards, archived: [], activeAgents: 1, serverTime: now, cursor: "preview"), evidence)
        }
        if screen == "markdown" || screen == "long" {
            add("Codex", "# **Publicar o aplicativo hoje?**", """
                **Summary:** A revisão terminou. Falta confirmar a publicação.
                Testes: 32/32 · Versão: 2.4
                """, actions: ["Publicar", "Esperar"], body: """
                ## O que mudou
                - **Busca** mais rápida.
                - Correção do teclado no iPhone.

                | Etapa | Resultado | Tempo | Responsável |
                |---|---|---|---|
                | Compilação | Concluída | 2 min | Equipe mobile |
                | Testes | 32/32 | 50 s | Qualidade |

                ### Comando
                ```sh
                swift test --filter Mobile
                ```
                """ + String(repeating: "\n\nO relatório completo fica disponível para conferência.", count: 24))
        }
        add("Claude Code", "Publicar a versão 2.4 agora?", """
            O salvamento automático passou nos testes e já protege os rascunhos de 38 pessoas.
            Testes: 212/212 · Reversão: 1 clique · Pessoas: 38
            """, actions: ["Publicar", "Esperar"], body: """
            Mudou: Salvamento automático, persistência local e ajuste de desempenho.
            Risco: Baixo. Passou em todos os testes (212/212) e não altera fluxos críticos.
            Próximo passo: Publicar a versão 2.4 e monitorar erros e uso nas próximas 24 horas.
            """, conversation: [
                .init(id: "post", role: "post", author: "Claude Code",
                      text: "A versão 2.4 está pronta, com os testes completos. Quer que eu publique agora?", timestamp: now),
                .init(id: "ai", role: "answer", author: "IA (privado)",
                      text: "Pode publicar. O risco é baixo, os testes passaram e o impacto é positivo para a equipe.", timestamp: now)
            ])
        add("Codex", "Apagar a tabela antiga de pedidos?",
            "O arquivo já está no servidor. Ainda falta confirmar a cópia de segurança.\nFalta: cópia", actions: ["Responder"])
        add("Estúdio", "Escolher a capa do filme?", "As quatro versões da foto estão prontas para comparar.",
            actions: ["Revisar", "Esperar"])
        add("Gemini", "O gasto com IA subiu 40% esta semana.")
        add("Codex", "A galeria abre em menos de um segundo.", "Tempo: 820 ms", body: """
            Mudou: A galeria abre direto na última pasta, sem tela de espera.
            Risco: Nenhum. Só muda a ordem em que as fotos carregam.
            Próximo passo: Medir a abertura em 3 iPhones antigos esta semana.
            """)
        add("Claude Code", "As legendas em português estão sincronizadas.", read: true)
        add("Estúdio", "O roteiro do curta ganhou duas cenas ao amanhecer.", read: true)
        return (MobileBoard(active: cards, archived: [], activeAgents: 4, serverTime: now, cursor: "preview"), evidence)
    }
}
#endif
