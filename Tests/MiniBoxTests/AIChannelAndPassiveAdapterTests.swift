import Foundation
import MiniBoxCore
import Testing
@testable import TickerTool

struct AIChannelFilterTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func item(_ source: String, minutesAgo: Double, pending: Bool = false, answered: Bool = false,
                      url: String? = nil, priority: TickerPriority = .normal, category: String? = nil) -> TickerItem {
        let date = now.addingTimeInterval(-minutesAgo * 60)
        var interaction: TickerInteractionState?
        if pending || answered {
            interaction = TickerInteractionState(
                status: answered ? .responded : .pending,
                templateID: "approval",
                actions: [TickerCardAction(id: "approve", label: "Aprovar", style: .primary)],
                response: answered ? TickerUserResponse(actionID: "approve", actionLabel: "Aprovar") : nil
            )
        }
        return TickerItem(text: "\(source) update", source: source, category: category, priority: priority,
                          urlString: url, createdAt: date, updatedAt: date, interaction: interaction)
    }

    @Test func subAgentsGroupUnderTheirParentChannel() {
        #expect(TickerAIChannelFilterState.channelName(for: item("Active Defense · Containment", minutesAgo: 1)) == "Active Defense")
        #expect(TickerAIChannelFilterState.channelName(for: item("  Active   Defense ·Digest", minutesAgo: 1)) == "Active Defense")
        #expect(TickerAIChannelFilterState.channelID(for: "Brain-Review") == TickerAIChannelFilterState.channelID(for: "brain-review"))

        let active = [
            item("Active Defense · Containment", minutesAgo: 30),
            item("Active Defense · Digest", minutesAgo: 10),
            item("Codex", minutesAgo: 5),
        ]
        let channels = TickerAIChannelFilterState().channels(from: active, archived: [])
        #expect(channels.map(\.name) == ["Codex", "Active Defense"])
        #expect(channels.first { $0.name == "Active Defense" }?.totalCount == 2)
    }

    @Test func channelsSortPendingFirstThenRecencyAndCountPages() {
        let active = [
            item("Codex", minutesAgo: 1),
            item("brain-review", minutesAgo: 90, pending: true),
            item("Atlas", minutesAgo: 20, url: "https://example.com/report"),
        ]
        let archived = [item("Atlas", minutesAgo: 600, category: "report"), item("Codex", minutesAgo: 900)]
        let channels = TickerAIChannelFilterState().channels(from: active, archived: archived)
        #expect(channels.map(\.name) == ["brain-review", "Codex", "Atlas"])
        #expect(channels[0].pendingCount == 1)
        let atlas = channels[2]
        #expect(atlas.totalCount == 2 && atlas.pagesCount == 2)
        #expect(atlas.latestDate == now.addingTimeInterval(-20 * 60))
        // Archived duplicates of an active item are counted once.
        let deduped = TickerAIChannelFilterState().channels(from: active, archived: active)
        #expect(deduped.reduce(0) { $0 + $1.totalCount } == active.count)
    }

    @Test func dateTypeAndStatusCombine() {
        let pendingNow = item("Codex", minutesAgo: 5, pending: true)
        let alertOld = item("Codex", minutesAgo: 60 * 30, priority: .urgent)
        let pageRecent = item("Codex", minutesAgo: 60, url: "https://example.com/page")
        let otherAI = item("Atlas", minutesAgo: 2, pending: true)
        let answeredArchived = item("Codex", minutesAgo: 60 * 2, answered: true)
        let silentArchived = item("Codex", minutesAgo: 60 * 3)
        let active = [pendingNow, alertOld, pageRecent, otherAI]
        let archived = [answeredArchived, silentArchived]

        var state = TickerAIChannelFilterState()
        #expect(!state.isActive)
        #expect(state.filter(active, archived: archived, now: now, calendar: utc) == active)

        state.selectedAI = TickerAIChannelFilterState.channelID(for: "Codex")
        #expect(state.isActive && !state.hasRefinements)
        #expect(state.filter(active, archived: archived, now: now, calendar: utc).map(\.id) == [pendingNow, alertOld, pageRecent].map(\.id))

        state.dateWindow = .last24h
        #expect(state.filter(active, archived: archived, now: now, calendar: utc).map(\.id) == [pendingNow, pageRecent].map(\.id))

        state.contractType = .pagesAndMocks
        #expect(state.filter(active, archived: archived, now: now, calendar: utc).map(\.id) == [pageRecent.id])

        state.contractType = .decisions
        state.status = .waiting
        #expect(state.filter(active, archived: archived, now: now, calendar: utc).map(\.id) == [pendingNow.id])

        state.contractType = .all
        state.status = .answered
        #expect(state.filter(active, archived: archived, now: now, calendar: utc).map(\.id) == [answeredArchived.id])

        state.status = .archived
        #expect(state.filter(active, archived: archived, now: now, calendar: utc).map(\.id) == [answeredArchived, silentArchived].map(\.id))

        state.dateWindow = .last7d
        state.status = .all
        state.contractType = .alerts
        #expect(state.filter(active, archived: archived, now: now, calendar: utc).map(\.id) == [alertOld.id])
        #expect(state.refinementCount == 2)

        state.clearRefinements()
        #expect(state.isActive && !state.hasRefinements)
        state.clear()
        #expect(state == TickerAIChannelFilterState())
    }

    @Test func todayUsesTheCalendarDay() {
        let midnight = utc.startOfDay(for: now)
        let justAfter = TickerItem(text: "a", source: "Codex", createdAt: midnight.addingTimeInterval(60), updatedAt: midnight.addingTimeInterval(60))
        let justBefore = TickerItem(text: "b", source: "Codex", createdAt: midnight.addingTimeInterval(-60), updatedAt: midnight.addingTimeInterval(-60))
        let state = TickerAIChannelFilterState(dateWindow: .today)
        #expect(state.filter([justAfter, justBefore], archived: [], now: now, calendar: utc).map(\.id) == [justAfter.id])
    }
}

struct PassiveDecisionAdapterTests {
    static let decisionsURL = "https://tyago.tail39447a.ts.net/sessions/decisions?session=brain-review-2026-12-13&plan=review-54"

    static let brainReviewMarkdown = """
    ## O plano
    A review nova custa 54% menos: um leitor em vez de dois e as 5 vistas num lugar só.

    ## As 5 decisões
    1. **Aprovar o plano?** O corte de 54% vem do leitor único. Recomendo sim.
    2. **Infraestrutura comum do devops com um leitor em vez de dois?** Menos máquinas paradas. Recomendo sim.
    3. **Subir o limite mensal de US$ 300 para US$ 450?** O pico de dezembro passou de US$ 300. Recomendo não; manter US$ 300 e revisar em janeiro.
    4. **Construir direto dos protótipos, sem novo desenho?**
       Os protótipos já passaram pela revisão visual. Recomendo sim.
    5. **Desligar o leitor antigo na mesma semana?** Há dois clientes que ainda o usam. Recomendado revisar com eles antes.

    Este cartão não aprova nada. Abra a página do plano e responda lá: \(decisionsURL)
    """

    static func brainReviewCard(actions: [TickerCardAction] = [TickerCardAction(id: "duvida", label: "Enviar dúvida")],
                                urlString: String? = nil, fullContent: String = brainReviewMarkdown) -> TickerItem {
        TickerItem(
            text: "Plano novo: review 54% mais barata e as 5 vistas. Preciso de 5 respostas",
            fullContent: fullContent,
            source: "brain-review",
            urlString: urlString,
            interaction: TickerInteractionState(templateID: "update", actions: actions)
        )
    }

    @Test func brainReviewCardYieldsFiveDecisionsAndTheSafePage() throws {
        let hint = try #require(TickerPassiveDecisionAdapter.analyze(Self.brainReviewCard()))
        #expect(hint.decisions.map(\.number) == [1, 2, 3, 4, 5])
        #expect(hint.decisions.map(\.title) == [
            "Aprovar o plano?",
            "Infraestrutura comum do devops com um leitor em vez de dois?",
            "Subir o limite mensal de US$ 300 para US$ 450?",
            "Construir direto dos protótipos, sem novo desenho?",
            "Desligar o leitor antigo na mesma semana?",
        ])
        #expect(hint.decisions.map(\.recommendation) == [.yes, .yes, .no, .yes, .review])
        #expect(hint.decisions[3].detail?.contains("revisão visual") == true)
        #expect(hint.externalDecisionURL?.absoluteString == Self.decisionsURL)
        #expect(hint.externalDecisionURL?.host() == "tyago.tail39447a.ts.net")
        #expect(hint.saysCardApprovesNothing)
    }

    @Test func unsafeLinksAreNeverTheExternalPage() throws {
        let body = Self.brainReviewMarkdown.replacingOccurrences(of: Self.decisionsURL, with: "http://127.0.0.1:8080/decisions")
        for unsafe in ["javascript:alert(1)", "file:///etc/passwd", "http://127.0.0.1:4789/decisions",
                       "https://127.0.0.1/decisions", "https://localhost/decisions", "https://user:pw@evil.example.com/x"] {
            let hint = try #require(TickerPassiveDecisionAdapter.analyze(Self.brainReviewCard(urlString: unsafe, fullContent: body)))
            #expect(hint.externalDecisionURL == nil, "accepted \(unsafe)")
            #expect(hint.decisions.count == 5)
        }
        // A safe sender URL wins over the body; an unsafe sender URL falls back to the body's safe link.
        let fallback = try #require(TickerPassiveDecisionAdapter.analyze(Self.brainReviewCard(urlString: "javascript:void(0)")))
        #expect(fallback.externalDecisionURL?.absoluteString == Self.decisionsURL)
        let preferred = try #require(TickerPassiveDecisionAdapter.analyze(Self.brainReviewCard(urlString: "https://example.com/plan")))
        #expect(preferred.externalDecisionURL?.absoluteString == "https://example.com/plan")
    }

    @Test func genThreeDecisionSheetCardsAreLeftAlone() throws {
        let sheet = try TickerDecisionSheetIngestion.parse(raw: ["items": [
            ["title": "Aprovar o plano?", "recommendation": "Recomendo sim."],
            ["title": "Subir o limite?", "recommendation": "Recomendo não."],
        ]] as [String: Any])
        var card = Self.brainReviewCard()
        card.interaction?.decisionSheet = sheet
        #expect(TickerPassiveDecisionAdapter.analyze(card) == nil)
    }

    @Test func cardsWithRealDecisionButtonsOrNoDecisionsAreLeftAlone() {
        let withApprove = Self.brainReviewCard(actions: [TickerCardAction(id: "approve", label: "Aprovar", style: .primary)],
                                               fullContent: Self.brainReviewMarkdown.replacingOccurrences(of: "Este cartão não aprova nada. ", with: ""))
        #expect(TickerPassiveDecisionAdapter.analyze(withApprove) == nil)

        let deploySteps = TickerItem(text: "Deploy concluído", fullContent: """
        ## Passos
        1. Build da imagem
        2. Migração do banco
        3. Troca de tráfego
        Tudo verde.
        """, source: "Codex")
        #expect(TickerPassiveDecisionAdapter.analyze(deploySteps) == nil)

        let oneQuestion = TickerItem(text: "Uma dúvida", fullContent: "1. **Aprovar o plano?** Recomendo sim.", source: "Codex")
        #expect(TickerPassiveDecisionAdapter.analyze(oneQuestion) == nil)

        let noCue = TickerItem(text: "Resumo", fullContent: "1. **Vendas** subiram\n2. **Custos** caíram", source: "Codex")
        #expect(TickerPassiveDecisionAdapter.analyze(noCue) == nil)
    }

    @Test func plainPostWithoutActionsStillAdapts() throws {
        let post = TickerItem(text: "Preciso de 2 respostas", fullContent: """
        1. Trocar o provedor de e-mail? Recomendo sim.
        2. Manter o plano atual até março? Recomendo não.
        """, source: "Atlas")
        let hint = try #require(TickerPassiveDecisionAdapter.analyze(post))
        #expect(hint.decisions.map(\.recommendation) == [.yes, .no])
        #expect(hint.externalDecisionURL == nil)
        #expect(!hint.saysCardApprovesNothing)
    }

    @Test func numberingRestartEndsTheDecisionList() {
        let body = """
        1. **Aprovar?** Recomendo sim.
        2. **Publicar?** Recomendo sim.

        ## Passos depois
        1. Rodar testes
        2. Abrir PR?
        """
        #expect(TickerPassiveDecisionAdapter.extractDecisions(from: body).map(\.title) == ["Aprovar?", "Publicar?"])
    }

    @Test func structuredReplyIsNumberedAndNeverAssumesAnAnswer() throws {
        let hint = try #require(TickerPassiveDecisionAdapter.analyze(Self.brainReviewCard()))
        let reply = TickerPassiveDecisionAdapter.structuredReply(
            for: hint, choices: [1: .accept, 3: .opposite, 5: .adjust], notes: [5: "  Só depois de falar com os 2 clientes  "]
        )
        let lines = reply.split(separator: "\n").map(String.init)
        #expect(lines == [
            "Respostas às 5 decisões:",
            "1. Aprovar o plano? — Aceito a recomendação (sim)",
            "2. Infraestrutura comum do devops com um leitor em vez de dois? — Sem resposta ainda",
            "3. Subir o limite mensal de US$ 300 para US$ 450? — Quero o oposto da recomendação (não)",
            "4. Construir direto dos protótipos, sem novo desenho? — Sem resposta ainda",
            "5. Desligar o leitor antigo na mesma semana? — Ajustar: Só depois de falar com os 2 clientes",
        ])
        #expect(TickerPassiveDecisionAdapter.structuredReply(for: hint, choices: [:]).components(separatedBy: "Sem resposta ainda").count == 6)
    }

    @Test func passiveBrainReviewCountsAsADecisionInTheTypeFilter() {
        #expect(TickerAIChannelFilterState.isDecision(Self.brainReviewCard()))
        #expect(!TickerAIChannelFilterState.isDecision(TickerItem(text: "Deploy ok", source: "Codex")))
    }
}
