import Foundation
import SwiftUI
@testable import MiniBoxCore
import Testing
@testable import TickerTool

@Suite("MiniBox — Dynamic 2-Way Decision UI & Adaptive Layer-2 Quality")
struct TickerDynamic2WayUIQualityTests {

    private let dump = """
    [INFO] inc_98ff999 entity:ab23abcd
    Versão: v4.3.1
    Latência: 42ms
    Testes: 32/32 · 100%
    Alterações: +12/-4
    Host: api.local
    O canário passou pelas verificações de estabilidade.
    Risco baixo para a próxima etapa.
    Rollback disponível em um clique.
    | Serviço | Resultado |
    | --- | --- |
    | API | OK |
    ```diff
    -count = 1
    +count = 2
    ```
    ```mermaid
    flowchart LR
    A[Canário] --> B[Produção]
    ```
    """

    @Test func rawLogBecomesSafeSummaryAndNativeBlocks() {
        let item = TickerItem(text: "Publicação (inc_98ff999)", details: "Ambiente: produção", fullContent: dump)
        let result = TickerAILayerEngine.extractStructuredView(for: item)
        #expect(result == TickerAILayerEngine.extractStructuredView(for: item))
        #expect(Set(result.metrics.map(\.value)) == ["42ms", "32/32", "100%", "v4.3.1", "+12/-4", "api.local"])
        #expect(result.bullets.count == 3 && result.bullets.allSatisfy { $0.count <= 105 })
        #expect(result.bullets.contains("Risco baixo para a próxima etapa."))
        #expect(result.blocks.contains(.table([["Serviço", "Resultado"], ["API", "OK"]])))
        #expect(result.blocks.contains(.flowchart("flowchart LR\nA[Canário] --> B[Produção]")))
        #expect(result.blocks.contains { if case .widget(.codeDiff(_, _, "diff", _)) = $0 { true } else { false } })
        #expect(result.blocks.contains { if case .widget(.keyValue(_, _, let rows)) = $0 { rows.first?.value == "produção" } else { false } })
        #expect(!String(describing: result).contains("inc_"))
        #expect(!String(describing: result).contains("entity:"))
        #expect(item.fullContent == dump)
    }

    @Test @MainActor func tickerLayersXLPreview() throws {
        _ = NSApplication.shared
        let suite = "minibox.test.layers.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let store = TickerStore(storageURL: url, defaults: defaults)
        let hud = TickerHUDController(store: store, config: .init(defaults: defaults), modeStore: .init(defaults: defaults),
                                      deckStore: .init(defaults: defaults), bus: .init(defaults: defaults), defaults: defaults)
        hud.config.displayScale.set(.ticker, readingScale: 1.44, density: .xl, persist: false)
        _ = store.post(text: "Sincronização concluída", source: "Codex", channel: "ops")
        _ = store.post(text: "Revisão da fila concluída", source: "Codex", channel: "release")
        _ = store.post(text: "Falha de conexão no ambiente de testes", source: "Antigravity", channel: "ops", priority: .breaking)
        let decision = try #require(store.post(text: "Publicar a nova versão em produção?", fullContent: dump,
                                               source: "Codex", channel: "release", priority: .urgent,
                                               interaction: .init(actions: [.init(id: "yes", label: "Publicar", style: .primary),
                                                                             .init(id: "no", label: "Aguardar")])))
        hud.open(decision)
        let frame = NSRect(x: 0, y: 0, width: 1570, height: 800)
        let surface = TickerSurfaceView(controller: hud, floating: true)
            .frame(width: frame.width, height: frame.height).environment(\.colorScheme, .dark)
            .background(Color(white: 0.1))
        let host = NSHostingView(rootView: surface)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        MiniBoxWindowDragInstaller.install(on: window)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: "/tmp/minibox44-ticker-layers-xl.png"), options: .atomic)
    }

    @Test @MainActor func pendingProjectsStayDistinctAndEveryItemAppearsOnce() {
        let decision = TickerInteractionState(actions: [.init(id: "ok", label: "OK")])
        let first = TickerItem(text: "acme/api#17", source: "CI", channel: "release", interaction: decision)
        let second = TickerItem(text: "https://github.com/acme/api/pull/17", source: "QA", channel: "checks",
                                priority: .breaking, interaction: decision)
        let unrelated = TickerItem(text: "acme/web#17", source: "CI", channel: "release", interaction: decision)
        let notice = TickerItem(text: "acme/api#17", source: "CI", channel: "release")
        let groups = TickerAILayerEngine(cacheURL: nil).buildSemanticClusters(for: [notice, first, unrelated, second, first])
        #expect(groups.map(\.itemIDs) == [[first.id, second.id], [unrelated.id], [notice.id]])
        #expect(groups.first?.hasCriticalAlert == true)
        #expect(groups.last?.hasPendingAction == false)
    }

    @Test func nativeDiagramResolvesLabelsAndRejectsPartialGraphs() {
        let flow = TickerFlowGraph("flowchart LR\nA[Teste] --> B{Revisão} --> C\nB --> D[Pausa]")
        #expect(flow?.paths == [["Teste", "Revisão", "C"], ["Revisão", "Pausa"]])
        #expect(TickerFlowGraph("graph TD; A --> B; click B callback") == nil)
        #expect(TickerFlowGraph("graph LR; " + String(repeating: "A --> ", count: 33) + "B") == nil)
    }

    @Test("TickerDecisionArchetype classifies deploy, security/WAF, code diff, choice/plan, quick question, and status cards deterministically")
    func archetypeClassificationAcrossContexts() {
        let deployCard = TickerItem(
            text: "Aprovar deploy v2.8 em produção?",
            details: "Ambiente: Produção · Rollout canário 10%",
            source: "Release Bot",
            channel: "releases",
            priority: .urgent,
            interaction: TickerInteractionState(
                actions: [
                    TickerCardAction(id: "approve", label: "Publicar", style: .primary),
                    TickerCardAction(id: "abort", label: "Abortar", style: .destructive)
                ],
                blocks: [
                    .checklist(id: "pre", title: "Pré-deploy", items: [
                        TickerChecklistItem(id: "c1", label: "Migrations validadas", checked: true),
                        TickerChecklistItem(id: "c2", label: "Canário verde", checked: false)
                    ])
                ]
            )
        )
        let deployType = TickerDecisionArchetype.classify(for: deployCard)
        #expect(deployType == .deployRelease)
        #expect(deployType.badgeLabel == "Deploy / Release")
        #expect(!deployType.symbolName.isEmpty)

        let wafCard = TickerItem(
            text: "[INVESTIGATING] waf_curl_sensitive_path on 189.68.90.167 (inc_a8225ee6bbae)",
            details: "Source: waf_logs · Rule: waf_curl_sensitive_path · Severity: HIGH · Events: 14",
            source: "Active Defense · WAF",
            channel: "waf-attacks",
            priority: .breaking,
            incidentStatus: .investigating
        )
        let wafType = TickerDecisionArchetype.classify(for: wafCard)
        #expect(wafType == .securityIncident)
        #expect(wafType.badgeLabel == "Incidente · Segurança")

        let codeDiffCard = TickerItem(
            text: "Revisar ajuste de middleware",
            source: "Codex",
            channel: "engineering",
            interaction: TickerInteractionState(
                actions: [TickerCardAction(id: "merge", label: "Aprovar PR", style: .primary)],
                blocks: [
                    .codeDiff(
                        id: "diff-1",
                        title: "AuthMiddleware.swift",
                        language: "swift",
                        snippet: """
                        --- a/AuthMiddleware.swift
                        +++ b/AuthMiddleware.swift
                        @@ -12,2 +12,3 @@
                        -return true
                        +guard verifySignature() else { return false }
                        +return true
                        """
                    )
                ]
            )
        )
        let codeType = TickerDecisionArchetype.classify(for: codeDiffCard)
        #expect(codeType == .codeReview)
        #expect(codeType.badgeLabel == "Revisão de Código")

        let choiceCard = TickerItem(
            text: "Escolher estratégia de cache local",
            source: "Architect",
            channel: "architecture",
            interaction: TickerInteractionState(
                actions: [TickerCardAction(id: "confirm", label: "Confirmar", style: .primary)],
                blocks: [
                    .choiceGroup(
                        id: "strategy",
                        title: "Opções",
                        options: [
                            TickerChoiceOption(id: "lru", label: "SHA-256 LRU em disco", detail: "Zero dependência externa"),
                            TickerChoiceOption(id: "sqlite", label: "SQLite local", detail: "Consultas mais ricas")
                        ],
                        multiSelect: false
                    )
                ]
            )
        )
        let choiceType = TickerDecisionArchetype.classify(for: choiceCard)
        #expect(choiceType == .planChoice)
        #expect(choiceType.badgeLabel == "Escolha de Plano")

        let quickQuestionCard = TickerItem(
            text: "Posso executar a suíte de testes agora?",
            source: "Claude",
            channel: "general",
            interaction: TickerInteractionState(
                actions: [
                    TickerCardAction(id: "yes", label: "Sim", style: .primary),
                    TickerCardAction(id: "no", label: "Depois", style: .secondary)
                ]
            )
        )
        let questionType = TickerDecisionArchetype.classify(for: quickQuestionCard)
        #expect(questionType == .quickQuestion)
        #expect(questionType.badgeLabel == "Pergunta do Agente")

        let statusCard = TickerItem(
            text: "Cluster prod saudável · latência p95 42ms",
            source: "Live Ops",
            channel: "status-digest",
            priority: .normal
        )
        let statusType = TickerDecisionArchetype.classify(for: statusCard)
        #expect(statusType == .statusUpdate)
        #expect(statusType.badgeLabel == "Status · Ops")

        // Explicit templateID takes precedence even with a minimal headline
        let templateDeployCard = TickerItem(
            text: "Confirmar agora?",
            source: "Agent",
            interaction: TickerInteractionState(
                templateID: "deploy_release_gate",
                actions: [TickerCardAction(id: "go", label: "Confirmar", style: .primary)]
            )
        )
        #expect(TickerDecisionArchetype.classify(for: templateDeployCard) == .deployRelease)
    }

    @Test("Smart Layer-1.5 highlight extraction strips opaque IDs, redacts secrets, counts diffs/checklists, and bounds output cleanly")
    func layer15HighlightExtractionHygieneAndBounds() {
        // 1. Noisy security alert with opaque inc_/entity:/UUID tokens
        let noisySecurity = TickerItem(
            text: "[INVESTIGATING] waf_curl_sensitive_path on 189.68.90.167 (inc_a8225ee6bbae)",
            details: "Source: waf_logs · Rule: waf_curl_sensitive_path · Severity: HIGH · Events: 14 · entity:deadbeef1234 · 550e8400-e29b-41d4-a716-446655440000",
            source: "Active Defense",
            channel: "waf-attacks",
            priority: .breaking,
            incidentStatus: .investigating
        )
        let secHighlights = TickerAILayerEngine.extractDecisionHighlights(for: noisySecurity, maxCount: 3)
        #expect(!secHighlights.isEmpty)
        #expect(secHighlights.count <= 3)
        #expect(secHighlights.contains(where: { $0.value == "189.68.90.167" }))
        for h in secHighlights {
            #expect(h.label.count <= 22)
            #expect(h.value.count <= 42)
            #expect(!h.value.contains("inc_a8225ee6bbae"))
            #expect(!h.value.contains("entity:deadbeef1234"))
            #expect(!h.value.contains("550e8400-e29b-41d4-a716-446655440000"))
            #expect(!h.value.contains("waf_curl_sensitive_path"))
        }

        // 2. Code diff + checklist + warning callout + sensitive key_value row
        let rich2Way = TickerItem(
            text: "Revisar patch de autenticação",
            source: "Codex",
            interaction: TickerInteractionState(
                actions: [TickerCardAction(id: "approve", label: "Aprovar", style: .primary)],
                blocks: [
                    .callout(
                        id: "warn-1",
                        tone: .warning,
                        title: "Atenção",
                        body: "Altera fluxo de sessão (inc_99aa88bb77cc) para 1200 usuários ativos em produção com impacto imediato"
                    ),
                    .codeDiff(
                        id: "d1",
                        title: "Session.swift",
                        language: "swift",
                        snippet: """
                        --- a/Session.swift
                        +++ b/Session.swift
                        @@ -1,2 +1,4 @@
                        -oldCall()
                        +newCall()
                        +auditCall()
                        +return ok
                        """
                    ),
                    .checklist(
                        id: "ck1",
                        title: "Verificações",
                        items: [
                            TickerChecklistItem(id: "1", label: "Testes unitários", checked: true),
                            TickerChecklistItem(id: "2", label: "Rollback pronto", checked: true),
                            TickerChecklistItem(id: "3", label: "Smoke test", checked: false)
                        ]
                    ),
                    .keyValue(
                        id: "kv1",
                        title: "Config",
                        rows: [
                            TickerKeyValueRow(label: "client_secret", value: "super_secret_value_123"),
                            TickerKeyValueRow(label: "Branch", value: "fix/session")
                        ]
                    )
                ]
            )
        )
        let richHighlights = TickerAILayerEngine.extractDecisionHighlights(for: rich2Way, maxCount: 3)
        #expect(richHighlights.count == 3)
        #expect(richHighlights[0].tone == .warning)
        #expect(!richHighlights[0].value.contains("inc_99aa88bb77cc"))
        #expect(richHighlights[0].value.count <= 42)
        #expect(richHighlights.contains(where: { $0.label == "Diff" && $0.value == "+3 / -1" }))
        #expect(richHighlights.contains(where: { $0.label == "Checklist" && $0.value == "2/3 marcados" }))
        for h in richHighlights {
            #expect(!h.label.lowercased().contains("secret"))
            #expect(!h.value.contains("super_secret_value_123"))
        }

        // 3. Diff counter ignores +++ / --- headers accurately
        let diffCounts = TickerAILayerEngine.diffLineCounts(in: "--- a/A.swift\n+++ b/A.swift\n-old\n+new1\n+new2\n context")
        #expect(diffCounts.added == 2)
        #expect(diffCounts.removed == 1)

        // 4. Unified diff inside fullContent extracts changed file count and diff stats
        let fullDiffItem = TickerItem(
            text: "PR #77 — refatoração",
            fullContent: """
            diff --git a/Sources/A.swift b/Sources/A.swift
            --- a/Sources/A.swift
            +++ b/Sources/A.swift
            @@ -1,1 +1,2 @@
            -let a = 1
            +let a = 2
            +let b = 3
            diff --git a/Sources/B.swift b/Sources/B.swift
            --- a/Sources/B.swift
            +++ b/Sources/B.swift
            @@ -1,1 +1,1 @@
            -old()
            +new()
            """,
            source: "Codex"
        )
        let fullDiffHighlights = TickerAILayerEngine.extractDecisionHighlights(for: fullDiffItem, maxCount: 3)
        #expect(fullDiffHighlights.contains(where: { $0.label == "Arquivos" && $0.value == "2 alterados" }))
        #expect(fullDiffHighlights.contains(where: { $0.label == "Diff" && $0.value == "+3 / -2" }))
    }

    @Test("Observer quick-prompt chips adapt to each archetype and 2-way pending state")
    func observerQuickPromptsAdaptToArchetype() {
        let pendingActions = [TickerCardAction(id: "ok", label: "OK", style: .primary)]

        let deployItem = TickerItem(
            text: "Aprovar deploy v3 em produção",
            interaction: TickerInteractionState(actions: pendingActions)
        )
        let securityItem = TickerItem(
            text: "Ataque WAF bloqueado",
            incidentStatus: .mitigating,
            interaction: TickerInteractionState(actions: pendingActions)
        )
        let codeItem = TickerItem(
            text: "Revisar PR #99",
            interaction: TickerInteractionState(
                actions: pendingActions,
                blocks: [.codeDiff(id: "d", title: "A.swift", language: "swift", snippet: "+let x = 1")]
            )
        )
        let planItem = TickerItem(
            text: "Escolher plano de arquitetura",
            interaction: TickerInteractionState(
                actions: pendingActions,
                blocks: [.choiceGroup(id: "c", title: "Plano", options: [.init(id: "a", label: "A")], multiSelect: false)]
            )
        )
        let questionItem = TickerItem(
            text: "Posso limpar os arquivos temporários?",
            interaction: TickerInteractionState(actions: pendingActions)
        )
        let statusItem = TickerItem(
            text: "Live ops digest · tudo saudável",
            channel: "status-digest"
        )
        let oneWaySecurityItem = TickerItem(
            text: "WAF bloqueou IP suspeito",
            incidentStatus: .blocked
        )

        let deployPrompts = TickerAILayerEngine.observerQuickPrompts(for: deployItem)
        let securityPrompts = TickerAILayerEngine.observerQuickPrompts(for: securityItem)
        let codePrompts = TickerAILayerEngine.observerQuickPrompts(for: codeItem)
        let planPrompts = TickerAILayerEngine.observerQuickPrompts(for: planItem)
        let questionPrompts = TickerAILayerEngine.observerQuickPrompts(for: questionItem)
        let statusPrompts = TickerAILayerEngine.observerQuickPrompts(for: statusItem)
        let oneWaySecurityPrompts = TickerAILayerEngine.observerQuickPrompts(for: oneWaySecurityItem)

        for prompts in [deployPrompts, securityPrompts, codePrompts, planPrompts, questionPrompts, statusPrompts, oneWaySecurityPrompts] {
            #expect(prompts.count >= 2 && prompts.count <= 3)
            #expect(prompts.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        }

        // Archetype-specific prompts differ meaningfully
        #expect(deployPrompts != codePrompts)
        #expect(codePrompts != planPrompts)
        #expect(securityPrompts != statusPrompts)
        #expect(deployPrompts.contains(where: { $0.lowercased().contains("deploy") || $0.lowercased().contains("reverter") }))
        #expect(codePrompts.contains(where: { $0.lowercased().contains("regressão") || $0.lowercased().contains("mudou") }))
        #expect(planPrompts.contains(where: { $0.lowercased().contains("prós") }))

        // 2-way cards offer "Sugerir resposta"; 1-way alerts do not pretend a reply can be sent
        #expect(deployPrompts.contains("Sugerir resposta"))
        #expect(questionPrompts.contains("Sugerir resposta"))
        #expect(!statusPrompts.contains("Sugerir resposta"))
        #expect(!oneWaySecurityPrompts.contains("Sugerir resposta"))
    }

    @Test("4-stage receipt progression strictly separates Transporte confirmado from Agente confirmou via declaredByAgent")
    func fourStageReceiptProgressionSemantics() {
        let baseActions = [TickerCardAction(id: "ok", label: "OK", style: .primary)]

        // Stage 1: Saved locally, awaiting transport
        let savedOnly = TickerInteractionState(status: .responded, actions: baseActions)
        let p1 = TickerReceiptProgression.evaluate(for: savedOnly)
        #expect(p1.steps.map(\.label) == ["Salvo", "Transporte", "Agente confirmou", "Concluído"])
        #expect(p1.steps.map(\.state) == [.completed, .active, .pending, .pending])

        // Stage 2: Transport confirmed (deliveredToAgentAt set, no agent receipt)
        let transportOnly = TickerInteractionState(
            status: .responded,
            actions: baseActions,
            deliveredToAgentAt: Date()
        )
        let p2 = TickerReceiptProgression.evaluate(for: transportOnly)
        #expect(p2.steps.map(\.state) == [.completed, .completed, .active, .pending])

        // Stage 2 (legacy non-declared received receipt): MUST NOT claim "Agente confirmou"
        let legacyNonDeclared = TickerInteractionState(
            status: .responded,
            actions: baseActions,
            agentReceipt: TickerAgentReceipt(phase: .received, declaredByAgent: false),
            deliveredToAgentAt: Date()
        )
        let p2Legacy = TickerReceiptProgression.evaluate(for: legacyNonDeclared)
        #expect(p2Legacy.steps.map(\.state) == [.completed, .completed, .active, .pending])

        // Stage 3: Explicitly declared by agent (`declaredByAgent == true`)
        let agentDeclared = TickerInteractionState(
            status: .responded,
            actions: baseActions,
            agentReceipt: TickerAgentReceipt(phase: .received, declaredByAgent: true),
            deliveredToAgentAt: Date()
        )
        let p3 = TickerReceiptProgression.evaluate(for: agentDeclared)
        #expect(p3.steps.map(\.state) == [.completed, .completed, .completed, .active])

        // Stage 4: Completed
        let completed = TickerInteractionState(
            status: .responded,
            actions: baseActions,
            agentReceipt: TickerAgentReceipt(phase: .completed, declaredByAgent: true),
            deliveredToAgentAt: Date()
        )
        let p4 = TickerReceiptProgression.evaluate(for: completed)
        #expect(p4.steps.map(\.state) == [.completed, .completed, .completed, .completed])

        // Failed state
        let failed = TickerInteractionState(
            status: .responded,
            actions: baseActions,
            agentReceipt: TickerAgentReceipt(phase: .failed, declaredByAgent: true, detail: "Timeout"),
            deliveredToAgentAt: Date()
        )
        let pFailed = TickerReceiptProgression.evaluate(for: failed)
        #expect(pFailed.steps.last?.state == TickerReceiptProgression.StepState.failed)
    }
}
