import AppKit
import Foundation
@testable import MiniBoxCore
import SwiftUI
import Testing
@testable import TickerTool

@Suite("Veto 2-Way Generation 5.1: TickerDeliveryPhase & Honest Delivery UI")
struct TickerDeliveryPhaseTests {
    private static let utc = TimeZone(identifier: "UTC")!
    /// Fixed reference timestamp: 2026-12-14 21:48:46 UTC.
    private static let t0 = Date(timeIntervalSince1970: 1_797_284_926)

    // MARK: - Phase transitions with fixed dates

    @Test("Question states: pending (listening / quiet / expiring), expired, cancelled")
    func questionStates() {
        let listening = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .pending,
                expiresAt: Self.t0.addingTimeInterval(180),
                hasLiveListener: true
            ),
            now: Self.t0,
            timeZone: Self.utc
        )
        #expect(listening.phase == .pending)
        #expect(listening.tone == .live)
        #expect(listening.text == "Codex espera sua resposta agora · expira em 3 min")
        #expect(!listening.showsTrack)
        #expect(!listening.needsEscalation)
        #expect(listening.needsPeriodicRefresh)

        let quiet = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(sender: "Codex", status: .pending, hasLiveListener: false),
            now: Self.t0,
            timeZone: Self.utc
        )
        #expect(quiet.phase == .pending)
        #expect(quiet.tone == .info)
        #expect(quiet.text == "Codex recebe sua resposta quando voltar")
        #expect(!quiet.needsPeriodicRefresh)

        let timedOut = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .pending,
                expiresAt: Self.t0.addingTimeInterval(-5)
            ),
            now: Self.t0,
            timeZone: Self.utc
        )
        #expect(timedOut.phase == .expired)
        #expect(timedOut.tone == .info)
        #expect(timedOut.text == "Esta pergunta expirou. Você ainda pode escrever para Codex")

        let cancelled = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(sender: "Codex", status: .cancelled),
            now: Self.t0,
            timeZone: Self.utc
        )
        #expect(cancelled.phase == .cancelled)
        #expect(cancelled.tone == .info)
        #expect(cancelled.text == "Codex encerrou esta pergunta")
    }

    @Test("Stored answer transitions cleanly through sent -> queued -> unclaimed with nextRecoveryAt")
    func undeliveredStoredTransitions() {
        let base = TickerDeliveryFacts(
            sender: "Codex",
            status: .responded,
            respondedAt: Self.t0,
            hasLiveListener: false
        )

        // 0s..2.9s: sent
        let at0 = TickerDeliveryPhase.evaluate(base, now: Self.t0, timeZone: Self.utc)
        #expect(at0.phase == .sent)
        #expect(at0.tone == .info)
        #expect(at0.text == "Enviado · 21:48:46")
        #expect(at0.shortLabel == "Enviado")
        #expect(at0.showsTrack)
        #expect(!at0.needsEscalation)
        #expect(at0.needsPeriodicRefresh)
        #expect(at0.steps.count == 5)
        #expect(at0.steps[0].state == .current)
        #expect(at0.steps[0].formattedTime == "21:48:46")
        #expect(at0.steps[1].state == .upcoming)
        #expect(at0.steps[1].formattedTime == nil)

        let at2_9 = TickerDeliveryPhase.evaluate(base, now: Self.t0.addingTimeInterval(2.9), timeZone: Self.utc)
        #expect(at2_9.phase == .sent)
        #expect(!at2_9.needsEscalation)

        // 3s..59.9s: queued (calm blue, never red, honest wording: never "a IA ainda não leu")
        let at12 = TickerDeliveryPhase.evaluate(base, now: Self.t0.addingTimeInterval(12), timeZone: Self.utc)
        #expect(at12.phase == .queued)
        #expect(at12.tone == .queued)
        #expect(at12.text == "Na fila · guardada, leitura ainda não confirmada · há 12 s")
        #expect(!at12.text.localizedCaseInsensitiveContains("a IA ainda não leu"))
        #expect(!at12.needsEscalation)
        #expect(at12.needsPeriodicRefresh)
        #expect(at12.steps[0].state == .reached)
        #expect(at12.steps[1].state == .current)
        #expect(at12.steps[2].state == .upcoming)

        let at59 = TickerDeliveryPhase.evaluate(base, now: Self.t0.addingTimeInterval(59.9), timeZone: Self.utc)
        #expect(at59.phase == .queued)
        #expect(!at59.needsEscalation)

        // Escalation happens strictly at >= 60s and formats nextRecoveryAt as "nova tentativa às HH:mm:ss"
        var withRetry = base
        withRetry.nextRecoveryAt = Self.t0.addingTimeInterval(300) // 21:53:46
        let at60 = TickerDeliveryPhase.evaluate(withRetry, now: Self.t0.addingTimeInterval(60), timeZone: Self.utc)
        #expect(at60.phase == .unclaimed)
        #expect(at60.tone == .attention)
        #expect(at60.text == "Ninguém buscou há 1 min · sua resposta está guardada · nova tentativa às 21:53:46")
        #expect(at60.nextRecoveryAt == Self.t0.addingTimeInterval(300))
        #expect(at60.needsEscalation)
        #expect(at60.needsPeriodicRefresh)

        let at120 = TickerDeliveryPhase.evaluate(base, now: Self.t0.addingTimeInterval(120), timeZone: Self.utc)
        #expect(at120.phase == .unclaimed)
        #expect(at120.tone == .attention)
        #expect(at120.text == "Ninguém buscou há 2 min · sua resposta está guardada")
        #expect(at120.needsEscalation)

        // Custom escalateAfter threshold
        let customBefore = TickerDeliveryPhase.evaluate(base, now: Self.t0.addingTimeInterval(29), escalateAfter: 30, timeZone: Self.utc)
        #expect(customBefore.phase == .queued)
        #expect(!customBefore.needsEscalation)
        let customAt = TickerDeliveryPhase.evaluate(base, now: Self.t0.addingTimeInterval(30), escalateAfter: 30, timeZone: Self.utc)
        #expect(customAt.phase == .unclaimed)
        #expect(customAt.needsEscalation)
    }

    @Test("Wake step shows honestly: started, queued, refused_pending_request, failed, and nil never says Chamando")
    func wakeResultWordingAndSteps() {
        let wakeAt = Self.t0.addingTimeInterval(1) // 21:48:47

        // wakeRequestedAt without wakeResult must NOT falsely claim "Chamando"
        let wakeUnconfirmed = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                wakeRequestedAt: wakeAt,
                wakeResult: nil
            ),
            now: Self.t0.addingTimeInterval(5),
            timeZone: Self.utc
        )
        #expect(wakeUnconfirmed.phase == .queued)
        #expect(!wakeUnconfirmed.text.localizedCaseInsensitiveContains("Chamando"))
        let hasUpcomingWakeStep = wakeUnconfirmed.steps.contains { $0.id == .waking && $0.state == .upcoming }
        #expect(hasUpcomingWakeStep)

        // wakeResult == "started" -> "Chamando no T3", calm queued tone, waking step current with exact time
        let wakeStarted = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                wakeRequestedAt: wakeAt,
                wakeResult: "started",
                wakeAttempts: 1,
                nextRecoveryAt: Self.t0.addingTimeInterval(60)
            ),
            now: Self.t0.addingTimeInterval(5),
            timeZone: Self.utc
        )
        #expect(wakeStarted.phase == .waking)
        #expect(wakeStarted.tone == .queued)
        #expect(wakeStarted.text == "Chamando no T3 · há 4 s · nova tentativa às 21:49:46")
        #expect(!wakeStarted.needsEscalation)
        #expect(wakeStarted.steps.count == 6)
        #expect(wakeStarted.steps[2].id == .waking)
        #expect(wakeStarted.steps[2].label == "Chamando")
        #expect(wakeStarted.steps[2].state == .current)
        #expect(wakeStarted.steps[2].formattedTime == "21:48:47")

        // wakeResult == "queued" -> "IA ocupada · aviso na fila do T3", NEVER "Chamando"
        let wakeQueued = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                wakeRequestedAt: wakeAt,
                wakeResult: "queued",
                wakeAttempts: 1
            ),
            now: Self.t0.addingTimeInterval(5),
            timeZone: Self.utc
        )
        #expect(wakeQueued.phase == .waking)
        #expect(wakeQueued.tone == .queued)
        #expect(wakeQueued.text == "IA ocupada · aviso na fila do T3 · há 4 s")
        #expect(!wakeQueued.text.localizedCaseInsensitiveContains("Chamando"))
        #expect(!wakeQueued.needsEscalation)
        #expect(wakeQueued.steps[2].id == .waking && wakeQueued.steps[2].label == "Fila T3")

        // wakeResult == "refused_pending_request" -> plain wording, attention tone, needsEscalation, NEVER "Chamando"
        let wakeRefused = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                wakeRequestedAt: wakeAt,
                wakeResult: "refused_pending_request",
                wakeAttempts: 1
            ),
            now: Self.t0.addingTimeInterval(5),
            timeZone: Self.utc
        )
        #expect(wakeRefused.phase == .waking)
        #expect(wakeRefused.tone == .attention)
        #expect(wakeRefused.needsEscalation)
        #expect(wakeRefused.text == "Aviso recusado no T3 · há pedido pendente na conversa · resposta guardada")
        #expect(!wakeRefused.text.localizedCaseInsensitiveContains("Chamando"))
        #expect(wakeRefused.steps[2].id == .waking && wakeRefused.steps[2].label == "Recusado")

        // wakeResult == "failed" -> plain wording, attention tone, needsEscalation, NEVER "Chamando"
        let wakeFailed = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                wakeRequestedAt: wakeAt,
                wakeResult: "failed",
                wakeAttempts: 2,
                nextRecoveryAt: Self.t0.addingTimeInterval(60)
            ),
            now: Self.t0.addingTimeInterval(5),
            timeZone: Self.utc
        )
        #expect(wakeFailed.phase == .waking)
        #expect(wakeFailed.tone == .attention)
        #expect(wakeFailed.needsEscalation)
        #expect(wakeFailed.text == "Falha ao chamar no T3 · resposta guardada · nova tentativa às 21:49:46")
        #expect(!wakeFailed.text.localizedCaseInsensitiveContains("Chamando"))
        #expect(wakeFailed.steps[2].id == .waking && wakeFailed.steps[2].label == "Falha T3")

        // An early wake that still produced no receipt by 60s escalates to unclaimed.
        let wakeTimedOut = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                wakeRequestedAt: wakeAt,
                wakeResult: "started"
            ),
            now: Self.t0.addingTimeInterval(60),
            timeZone: Self.utc
        )
        #expect(wakeTimedOut.phase == .unclaimed)
        #expect(wakeTimedOut.tone == .attention)
        #expect(wakeTimedOut.needsEscalation)

        // Post-deadline manual wake with wakeResult == "started" shows waking briefly, then returns to unclaimed.
        let manualWakeFacts = TickerDeliveryFacts(
            sender: "Codex",
            status: .responded,
            respondedAt: Self.t0,
            wakeRequestedAt: Self.t0.addingTimeInterval(65),
            wakeResult: "started",
            wakeAttempts: 2
        )
        let manualWakeNow = TickerDeliveryPhase.evaluate(manualWakeFacts, now: Self.t0.addingTimeInterval(69), timeZone: Self.utc)
        #expect(manualWakeNow.phase == .waking)
        #expect(manualWakeNow.text == "Chamando no T3 · há 4 s · tentativa 2")
        let manualWakeExpired = TickerDeliveryPhase.evaluate(manualWakeFacts, now: Self.t0.addingTimeInterval(85), timeZone: Self.utc)
        #expect(manualWakeExpired.phase == .unclaimed)
        #expect(manualWakeExpired.needsEscalation)
    }

    @Test("Entregue ao ouvinte is calm queued (NEVER green), escalates at 60 s after hand-off, and only declaredByAgent receipt turns green")
    func deliveredToListenerEscalationAndExplicitReceipt() {
        let deliveredAt = Self.t0.addingTimeInterval(1)   // 21:48:47
        let receivedAt = Self.t0.addingTimeInterval(3)    // 21:48:49
        let completedAt = Self.t0.addingTimeInterval(19)  // 21:49:05

        // Delivered to listener before 60 s: ALWAYS calm .queued (NEVER .live green) across every transport
        for (rawVia, expectedSuffix) in [
            ("t3", " · via T3"),
            ("mcp_inbox", " · via inbox"),
            ("inbox_wait", " · via inbox"),
            ("sse", " · via stream"),
            ("webhook", " · via webhook"),
            (nil as String?, ""),
        ] {
            let eval = TickerDeliveryPhase.evaluate(
                TickerDeliveryFacts(
                    sender: "Codex",
                    status: .responded,
                    respondedAt: Self.t0,
                    deliveredAt: deliveredAt,
                    deliveredVia: rawVia
                ),
                now: Self.t0.addingTimeInterval(10),
                timeZone: Self.utc
            )
            #expect(eval.phase == .delivered)
            #expect(eval.tone == .queued, "Entregue ao ouvinte must be calm queued, never green")
            #expect(eval.tone != .live)
            #expect(eval.text == "Entregue ao ouvinte · leitura pendente há 9 s\(expectedSuffix)")
            #expect(!eval.needsEscalation)
            #expect(eval.needsPeriodicRefresh)
            #expect(eval.steps[0].formattedTime == "21:48:46")
            #expect(eval.steps[2].state == .current)
            #expect(eval.steps[2].formattedTime == "21:48:47")
            #expect(eval.steps[3].state == .upcoming)
        }

        // Redelivery count and nextRecoveryAt show on hand-off while receipt is pending
        let redelivered = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                deliveredAt: deliveredAt,
                deliveredVia: "inbox_wait",
                nextRecoveryAt: Self.t0.addingTimeInterval(60),
                redeliveryCount: 2
            ),
            now: Self.t0.addingTimeInterval(35),
            timeZone: Self.utc
        )
        #expect(redelivered.phase == .delivered)
        #expect(redelivered.tone == .queued)
        #expect(redelivered.text == "Entregue ao ouvinte · leitura pendente há 34 s · via inbox · 2 reenvios · nova tentativa às 21:49:46")

        // Escalation at >= 60 s WITHOUT a receipt, INCLUDING after hand-off!
        let escalatedAfterHandOff = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                deliveredAt: deliveredAt,
                deliveredVia: "inbox_wait",
                nextRecoveryAt: Self.t0.addingTimeInterval(300),
                redeliveryCount: 1
            ),
            now: Self.t0.addingTimeInterval(65),
            timeZone: Self.utc
        )
        #expect(escalatedAfterHandOff.phase == .unclaimed)
        #expect(escalatedAfterHandOff.tone == .attention)
        #expect(escalatedAfterHandOff.needsEscalation)
        #expect(escalatedAfterHandOff.text == "Entregue ao ouvinte · leitura não confirmada há 1 min · via inbox · 1 reenvio · nova tentativa às 21:53:46")
        #expect(escalatedAfterHandOff.steps[2].id == .delivered && escalatedAfterHandOff.steps[2].state == .current)
        #expect(escalatedAfterHandOff.steps[2].formattedTime == "21:48:47")
        #expect(escalatedAfterHandOff.steps[3].state == .upcoming)

        // Transport auto-receipt (declaredByAgent == false) must NEVER turn green or stop 60 s escalation
        let undeclaredEarly = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                deliveredAt: deliveredAt,
                deliveredVia: "mcp_inbox",
                receiptPhase: .received,
                receiptAt: receivedAt,
                declaredByAgent: false
            ),
            now: completedAt,
            timeZone: Self.utc
        )
        #expect(undeclaredEarly.phase == .delivered)
        #expect(undeclaredEarly.tone == .queued)

        let undeclaredLate = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                deliveredAt: deliveredAt,
                deliveredVia: "mcp_inbox",
                receiptPhase: .received,
                receiptAt: receivedAt,
                declaredByAgent: false
            ),
            now: Self.t0.addingTimeInterval(75),
            timeZone: Self.utc
        )
        #expect(undeclaredLate.phase == .unclaimed)
        #expect(undeclaredLate.tone == .attention)
        #expect(undeclaredLate.needsEscalation)

        // Explicit agent receipt (declaredByAgent == true): ONLY case where an answer turns green (.live)
        let received = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                deliveredAt: deliveredAt,
                deliveredVia: "t3",
                receiptPhase: .received,
                receiptAt: receivedAt,
                declaredByAgent: true
            ),
            now: Self.t0.addingTimeInterval(120),
            timeZone: Self.utc
        )
        #expect(received.phase == .received)
        #expect(received.tone == .live)
        #expect(received.text == "Codex confirmou leitura · 21:48:49")
        #expect(!received.needsEscalation)
        #expect(!received.needsPeriodicRefresh)
        #expect(received.steps[2].state == .reached)
        #expect(received.steps[2].formattedTime == "21:48:47")
        #expect(received.steps[3].state == .current)
        #expect(received.steps[3].formattedTime == "21:48:49")
        #expect(received.steps[4].state == .upcoming)

        // Completed with detail
        let done = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                deliveredAt: deliveredAt,
                deliveredVia: "t3",
                receiptPhase: .completed,
                receiptAt: completedAt,
                receiptDetail: "Variante A aplicada",
                declaredByAgent: true
            ),
            now: completedAt.addingTimeInterval(10),
            timeZone: Self.utc
        )
        #expect(done.phase == .completed)
        #expect(done.tone == .done)
        #expect(done.text == "Feito · Variante A aplicada")
        #expect(!done.needsEscalation)
        #expect(!done.needsPeriodicRefresh)
        let allDoneStepsReached = done.steps.allSatisfy(\.isReached)
        #expect(allDoneStepsReached)
        #expect(done.steps[4].label == "Feito")
        #expect(done.steps[4].state == .current)
        #expect(done.steps[4].formattedTime == "21:49:05")

        // Failed with detail
        let failed = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                deliveredAt: deliveredAt,
                deliveredVia: "mcp_inbox",
                receiptPhase: .failed,
                receiptAt: completedAt,
                receiptDetail: "Build quebrou nos testes",
                declaredByAgent: true
            ),
            now: completedAt.addingTimeInterval(10),
            timeZone: Self.utc
        )
        #expect(failed.phase == .failed)
        #expect(failed.tone == .failed)
        #expect(failed.text == "Falhou · Build quebrou nos testes")
        #expect(!failed.needsEscalation)
        #expect(failed.steps[4].label == "Falhou")
        #expect(failed.steps[4].state == .current)
        #expect(failed.steps[4].formattedTime == "21:49:05")
    }

    @Test("Unknown timestamps render as \"—\" and are never reconstructed from later receipts or now")
    func unknownTimestampsShowEmDashNeverReconstructed() {
        let receivedAt = Self.t0.addingTimeInterval(3)    // 21:48:49
        let completedAt = Self.t0.addingTimeInterval(19)  // 21:49:05

        // Completed receipt with deliveredAt known: receivedAt is NOT known and must NOT copy completedAt!
        let done = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                deliveredAt: Self.t0.addingTimeInterval(1),
                receiptPhase: .completed,
                receiptAt: completedAt,
                declaredByAgent: true
            ),
            now: completedAt.addingTimeInterval(10),
            timeZone: Self.utc
        )
        #expect(done.timestamps.receivedAt == nil)
        #expect(done.steps[3].id == .received)
        #expect(done.steps[3].timestamp == nil)
        #expect(done.steps[3].formattedTime == "—")
        #expect(done.steps[4].formattedTime == "21:49:05")

        // Received receipt without deliveredAt: delivered step shows "—", never copied from receivedAt!
        let receivedNoDelivery = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                deliveredAt: nil,
                receiptPhase: .received,
                receiptAt: receivedAt,
                declaredByAgent: true
            ),
            now: completedAt,
            timeZone: Self.utc
        )
        #expect(receivedNoDelivery.timestamps.deliveredAt == nil)
        #expect(receivedNoDelivery.steps[2].id == .delivered)
        #expect(receivedNoDelivery.steps[2].timestamp == nil)
        #expect(receivedNoDelivery.steps[2].formattedTime == "—")
        #expect(receivedNoDelivery.steps[3].formattedTime == "21:48:49")

        // Received receipt with nil receiptAt: text and step show "—", never invented from respondedAt or now!
        let receivedNoTime = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: Self.t0,
                deliveredAt: nil,
                receiptPhase: .received,
                receiptAt: nil,
                declaredByAgent: true
            ),
            now: completedAt,
            timeZone: Self.utc
        )
        #expect(receivedNoTime.text == "Codex confirmou leitura · —")
        #expect(receivedNoTime.steps[3].formattedTime == "—")

        // Completed with all timestamps missing: every reached step shows "—", text says "Feito · —"
        let allUnknownDone = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: nil,
                deliveredAt: nil,
                receiptPhase: .completed,
                receiptAt: nil,
                declaredByAgent: true
            ),
            now: completedAt,
            timeZone: Self.utc
        )
        #expect(allUnknownDone.text == "Feito · —")
        let allUnknownDoneDashed = allUnknownDone.steps.allSatisfy { $0.timestamp == nil && $0.formattedTime == "—" }
        #expect(allUnknownDoneDashed)

        // Failed with missing timestamps: text says "Falhou · —"
        let allUnknownFailed = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Codex",
                status: .responded,
                respondedAt: nil,
                deliveredAt: nil,
                receiptPhase: .failed,
                receiptAt: nil,
                declaredByAgent: true
            ),
            now: completedAt,
            timeZone: Self.utc
        )
        #expect(allUnknownFailed.text == "Falhou · —")
        let allUnknownFailedDashed = allUnknownFailed.steps.allSatisfy { $0.timestamp == nil && $0.formattedTime == "—" }
        #expect(allUnknownFailedDashed)
    }

    @Test("\"Não entregue\" never appears for any stored answer; only on persistence failure")
    func naoEntregueOnlyOnPersistenceFailure() {
        let storedScenarios: [(TickerDeliveryFacts, Date)] = [
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, hasLiveListener: false), Self.t0),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, hasLiveListener: false), Self.t0.addingTimeInterval(12)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, hasLiveListener: false), Self.t0.addingTimeInterval(59)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, hasLiveListener: false), Self.t0.addingTimeInterval(60)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, hasLiveListener: false), Self.t0.addingTimeInterval(960)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, wakeRequestedAt: Self.t0, wakeResult: "started", hasLiveListener: false), Self.t0.addingTimeInterval(4)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, wakeRequestedAt: Self.t0, wakeResult: "queued", hasLiveListener: false), Self.t0.addingTimeInterval(4)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, wakeRequestedAt: Self.t0, wakeResult: "refused_pending_request", hasLiveListener: false), Self.t0.addingTimeInterval(4)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, wakeRequestedAt: Self.t0, wakeResult: "failed", hasLiveListener: false), Self.t0.addingTimeInterval(4)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, deliveredAt: Self.t0.addingTimeInterval(1), deliveredVia: "inbox_wait"), Self.t0.addingTimeInterval(90)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, hasLiveListener: false, deliveryError: "Webhook 502"), Self.t0.addingTimeInterval(15)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, hasLiveListener: false, deliveryError: "Webhook 502"), Self.t0.addingTimeInterval(120)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, deliveredAt: Self.t0.addingTimeInterval(1), deliveredVia: "t3"), Self.t0.addingTimeInterval(5)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, deliveredAt: Self.t0.addingTimeInterval(1), receiptPhase: .received, receiptAt: Self.t0.addingTimeInterval(3), declaredByAgent: true), Self.t0.addingTimeInterval(10)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, receiptPhase: .completed, receiptAt: Self.t0.addingTimeInterval(10), receiptDetail: "Pronto", declaredByAgent: true), Self.t0.addingTimeInterval(15)),
            (TickerDeliveryFacts(sender: "Local Agent", status: .responded, respondedAt: Self.t0, receiptPhase: .failed, receiptAt: Self.t0.addingTimeInterval(10), receiptDetail: "Timeout", declaredByAgent: true), Self.t0.addingTimeInterval(15)),
        ]
        for (facts, now) in storedScenarios {
            let eval = TickerDeliveryPhase.evaluate(facts, now: now, timeZone: Self.utc)
            #expect(
                !eval.text.localizedCaseInsensitiveContains("Não entregue"),
                "Stored answer phase \(eval.phase) must never say 'Não entregue': got '\(eval.text)'"
            )
        }

        let persistFailure = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(
                sender: "Local Agent",
                status: .responded,
                respondedAt: Self.t0,
                persistenceError: "Disco sem espaço"
            ),
            now: Self.t0,
            timeZone: Self.utc
        )
        #expect(persistFailure.phase == .failed)
        #expect(persistFailure.tone == .failed)
        #expect(persistFailure.text == "Não entregue · Disco sem espaço")
    }

    @Test("TickerDeliveryFacts(state:hasLiveListener:) maps all generation 5.1 interaction fields")
    func stateAdapterMapsExistingFields() {
        let wakeAt = Self.t0.addingTimeInterval(1)
        let delivered = Self.t0.addingTimeInterval(2)
        let received = Self.t0.addingTimeInterval(5)
        let nextRetry = Self.t0.addingTimeInterval(60)
        var state = TickerInteractionState(
            interactionID: "int_demo_1",
            status: .responded,
            provenance: "Opus Driver",
            response: TickerUserResponse(actionID: "approve", actionLabel: "Aprovar", respondedAt: Self.t0),
            agentReceipt: TickerAgentReceipt(phase: .received, declaredByAgent: true, detail: "Lendo", updatedAt: received),
            deliveredToAgentAt: delivered,
            deliveredVia: "mcp_inbox",
            deliveryError: "Transient timeout"
        )
        state.wakeRequestedAt = wakeAt
        state.wakeResult = "queued"
        state.wakeAttempts = 2
        state.nextRecoveryAt = nextRetry
        state.redeliveryCount = 3

        let facts = TickerDeliveryFacts(state: state, hasLiveListener: true)
        #expect(facts.sender == "Opus Driver")
        #expect(facts.respondedAt == Self.t0)
        #expect(facts.deliveredAt == delivered)
        #expect(facts.deliveredVia == "mcp_inbox")
        #expect(facts.receiptPhase == .received)
        #expect(facts.receiptAt == received)
        #expect(facts.receiptDetail == "Lendo")
        #expect(facts.declaredByAgent)
        #expect(facts.wakeRequestedAt == wakeAt)
        #expect(facts.wakeResult == "queued")
        #expect(facts.wakeAttempts == 2)
        #expect(facts.nextRecoveryAt == nextRetry)
        #expect(facts.redeliveryCount == 3)
        #expect(facts.hasLiveListener)
        #expect(facts.deliveryError == "Transient timeout")
        #expect(facts.persistenceError == nil)
    }

    @MainActor
    @Test("Bar, Theater, receipt line and AI-layer strings all come from the same TickerDeliveryPhase evaluator")
    func singleEvaluatorAcrossAllSurfaces() throws {
        let suite = "minibox.test.single-eval.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: storage)
        }
        let store = TickerStore(storageURL: storage)
        let hud = TickerHUDController(store: store, config: .init(defaults: defaults), defaults: defaults)

        func makeState(
            deliveredAt: Date? = nil,
            deliveredVia: String? = nil,
            wakeAt: Date? = nil,
            wakeResult: String? = nil,
            nextRecoveryAt: Date? = nil,
            receipt: TickerAgentReceipt? = nil
        ) -> TickerInteractionState {
            var state = TickerInteractionState(
                status: .responded,
                provenance: "Agente Unificado",
                actions: [TickerCardAction(id: "ok", label: "Aprovar", style: .primary)],
                response: TickerUserResponse(actionID: "ok", actionLabel: "Aprovar", respondedAt: Self.t0),
                agentReceipt: receipt,
                deliveredToAgentAt: deliveredAt,
                deliveredVia: deliveredVia
            )
            state.wakeRequestedAt = wakeAt
            state.wakeResult = wakeResult
            state.nextRecoveryAt = nextRecoveryAt
            return state
        }

        let scenarios: [(String, TickerInteractionState, Date)] = [
            ("sent", makeState(), Self.t0.addingTimeInterval(1)),
            ("queued", makeState(), Self.t0.addingTimeInterval(12)),
            ("wake-started", makeState(wakeAt: Self.t0.addingTimeInterval(1), wakeResult: "started"), Self.t0.addingTimeInterval(5)),
            ("wake-queued", makeState(wakeAt: Self.t0.addingTimeInterval(1), wakeResult: "queued"), Self.t0.addingTimeInterval(5)),
            ("wake-refused", makeState(wakeAt: Self.t0.addingTimeInterval(1), wakeResult: "refused_pending_request"), Self.t0.addingTimeInterval(5)),
            ("wake-failed", makeState(wakeAt: Self.t0.addingTimeInterval(1), wakeResult: "failed"), Self.t0.addingTimeInterval(5)),
            ("delivered-pending", makeState(deliveredAt: Self.t0.addingTimeInterval(1), deliveredVia: "inbox_wait"), Self.t0.addingTimeInterval(10)),
            ("overdue-undelivered", makeState(nextRecoveryAt: Self.t0.addingTimeInterval(300)), Self.t0.addingTimeInterval(70)),
            ("overdue-after-handoff", makeState(deliveredAt: Self.t0.addingTimeInterval(1), deliveredVia: "inbox_wait"), Self.t0.addingTimeInterval(70)),
            ("received", makeState(deliveredAt: Self.t0.addingTimeInterval(1), receipt: .init(phase: .received, declaredByAgent: true, updatedAt: Self.t0.addingTimeInterval(3))), Self.t0.addingTimeInterval(20)),
            ("completed", makeState(deliveredAt: Self.t0.addingTimeInterval(1), receipt: .init(phase: .completed, declaredByAgent: true, detail: "Aplicado", updatedAt: Self.t0.addingTimeInterval(8))), Self.t0.addingTimeInterval(20)),
            ("failed", makeState(deliveredAt: Self.t0.addingTimeInterval(1), receipt: .init(phase: .failed, declaredByAgent: true, detail: "Erro", updatedAt: Self.t0.addingTimeInterval(8))), Self.t0.addingTimeInterval(20)),
        ]

        for (label, interaction, now) in scenarios {
            let item = TickerItem(text: "Cenário \(label)", source: "Agente Unificado", interaction: interaction)
            let direct = TickerDeliveryPhase.evaluate(state: interaction, sender: item.source, hasLiveListener: false, now: now)
            let aiLabel = TickerAILayerEngine.statusLabel(for: item, now: now)
            let barEval = try #require(hud.barDeliveryEvaluation(for: item, now: now))
            let theater = try #require(TickerTheaterAnswerState.evaluate(interaction, sender: item.source, now: now))
            let receiptLine = try #require(TickerReceiptLine.evaluate(for: interaction, sender: item.source, isListening: false, now: now))

            #expect(aiLabel == direct.shortLabel, "AI layer label diverged on \(label)")
            #expect(barEval == direct, "Bar evaluator diverged on \(label)")
            #expect(barEval.shortLabel == aiLabel, "Bar shortLabel diverged from AI layer on \(label)")
            #expect(theater.evaluation == direct, "Theater evaluator diverged on \(label)")
            #expect(theater.title == direct.text, "Theater title diverged on \(label)")
            #expect(theater.shortLabel == direct.shortLabel, "Theater shortLabel diverged on \(label)")
            #expect(receiptLine.text == direct.text, "ReceiptLine text diverged on \(label)")
        }
    }

    @MainActor
    @Test("Overdue answers stay visible in the bar past 120 s until receipt arrives or Tiago dismisses them")
    func overdueAttentionRowPersistsPast120sUntilReceiptOrDismiss() throws {
        let suite = "minibox.test.overdue-bar.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: storage)
        }
        let store = TickerStore(storageURL: storage)
        let hud = TickerHUDController(store: store, config: .init(defaults: defaults), defaults: defaults)

        let responseA = TickerUserResponse(actionID: "ok", actionLabel: "Aprovar", respondedAt: Self.t0)
        var stateA = TickerInteractionState(
            interactionID: "int_overdue_handoff",
            status: .responded,
            provenance: "Agente A",
            actions: [TickerCardAction(id: "ok", label: "Aprovar", style: .primary)],
            response: responseA,
            deliveredToAgentAt: Self.t0.addingTimeInterval(2),
            deliveredVia: "inbox_wait"
        )
        stateA.nextRecoveryAt = Self.t0.addingTimeInterval(300)
        let itemA = try #require(store.post(text: "Publicar build?", source: "Agente A", interaction: stateA))

        let responseB = TickerUserResponse(actionID: "ok", actionLabel: "Seguir", respondedAt: Self.t0.addingTimeInterval(1))
        let stateB = TickerInteractionState(
            interactionID: "int_overdue_queued",
            status: .responded,
            provenance: "Agente B",
            actions: [TickerCardAction(id: "ok", label: "Seguir", style: .primary)],
            response: responseB
        )
        let itemB = try #require(store.post(text: "Rodar migração?", source: "Agente B", interaction: stateB))

        hud.open(itemA)
        hud.didRespond(to: itemA.id)
        hud.leave(itemA.id) // Detail closed after 850 ms
        #expect(hud.state.selectedItemID == nil)

        // Before 60 s: not overdue yet
        #expect(hud.overdueAnsweredItems(now: Self.t0.addingTimeInterval(30)).isEmpty)
        #expect(hud.shouldClearAnsweredReceipt(for: itemA.id, now: Self.t0.addingTimeInterval(30)))

        // At 65 s and past 120 s (180 s): BOTH overdue answers stay visible in the bar (including after hand-off)
        let at65 = hud.overdueAnsweredItems(now: Self.t0.addingTimeInterval(65))
        #expect(at65.map(\.id) == [itemA.id, itemB.id])
        let at180 = hud.overdueAnsweredItems(now: Self.t0.addingTimeInterval(180))
        #expect(at180.map(\.id) == [itemA.id, itemB.id])
        #expect(!hud.shouldClearAnsweredReceipt(for: itemA.id, now: Self.t0.addingTimeInterval(180)))

        // When an explicit agent receipt arrives for itemB, it leaves the overdue list automatically
        store.updateInteraction(interactionID: stateB.interactionID) {
            $0.agentReceipt = TickerAgentReceipt(phase: .received, declaredByAgent: true, updatedAt: Self.t0.addingTimeInterval(185))
        }
        let afterReceiptB = hud.overdueAnsweredItems(now: Self.t0.addingTimeInterval(190))
        #expect(afterReceiptB.map(\.id) == [itemA.id])

        // When Tiago dismisses itemA's attention row, it clears immediately and allows receipt clearing
        hud.dismissOverdueAttention(for: itemA)
        #expect(hud.overdueAnsweredItems(now: Self.t0.addingTimeInterval(195)).isEmpty)
        #expect(hud.answeredID == nil)
        #expect(hud.shouldClearAnsweredReceipt(for: itemA.id, now: Self.t0.addingTimeInterval(195)))
    }

    @MainActor
    @Test("Reroute lists active sessions, hides when empty, and reports false return honestly")
    func rerouteSessionsFilteringAndHonestFeedback() throws {
        let now = Self.t0
        let rawSessions: [(principalID: String, lastSeen: Date)] = [
            ("local:owner-1", now),
            ("local:codex-review", now.addingTimeInterval(-5)),
            ("   ", now),
            ("remote-agent", now.addingTimeInterval(-20)),
        ]
        let filtered = TickerDeliveryPhase.rerouteTargets(from: rawSessions, excludingOwner: "local:owner-1")
        #expect(filtered.map(\.principalID) == ["local:codex-review", "remote-agent"])
        #expect(filtered[0].displayName == "codex-review")
        #expect(filtered[1].displayName == "remote-agent")

        let emptyWhenOnlyOwner = TickerDeliveryPhase.rerouteTargets(
            from: [("local:owner-1", now)],
            excludingOwner: "local:owner-1"
        )
        #expect(emptyWhenOnlyOwner.isEmpty)

        // Honest result feedback: false -> "Não consegui reenviar"
        let suite = "minibox.test.reroute.\(UUID())"
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer { try? FileManager.default.removeItem(at: storage) }
        let store = TickerStore(storageURL: storage)
        let brokerResult = TickerResponseBroker.shared.reroute(
            responseID: UUID(),
            toPrincipalID: "local:codex-review",
            store: store
        )
        let failFeedback = TickerRerouteFeedback.evaluate(succeeded: brokerResult, targetPrincipalID: "local:codex-review")
        #expect(!failFeedback.succeeded)
        #expect(failFeedback.message == "Não consegui reenviar")

        let okFeedback = TickerRerouteFeedback.evaluate(succeeded: true, targetPrincipalID: "local:codex-review")
        #expect(okFeedback.succeeded)
        #expect(okFeedback.message == "Reenviado para codex-review")

        // View hides reroute menu when rerouteSessions is empty, and shows feedback when provided
        let unclaimed = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(sender: "Agente Demo", status: .responded, respondedAt: Self.t0),
            now: Self.t0.addingTimeInterval(120),
            timeZone: Self.utc
        )
        func renderHeight(_ view: some View) throws -> CGFloat {
            let renderer = ImageRenderer(
                content: view
                    .frame(width: 280)
                    .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1.0, density: .balanced))
                    .environment(\.colorScheme, .dark)
            )
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            return CGFloat(image.height) / 2
        }
        let withoutReroute = try renderHeight(
            TickerDeliveryTrack(evaluation: unclaimed, rerouteSessions: [], onWake: {}, onRerouteToSession: { _ in }, onCopy: {})
        )
        let withReroute = try renderHeight(
            TickerDeliveryTrack(evaluation: unclaimed, rerouteSessions: filtered, onWake: {}, onRerouteToSession: { _ in }, onCopy: {})
        )
        let withFeedback = try renderHeight(
            TickerDeliveryTrack(
                evaluation: unclaimed,
                rerouteSessions: filtered,
                rerouteFeedback: failFeedback,
                onWake: {},
                onRerouteToSession: { _ in },
                onCopy: {}
            )
        )
        #expect(withReroute > withoutReroute + 16, "Reroute menu should render when active sessions exist and hide when empty")
        #expect(withFeedback > withReroute + 10, "Reroute failure feedback should render below recovery buttons")
    }

    @Test("Copiar com contexto includes headline, question, answer, interaction_id and response_id")
    func contextClipboardIncludesAllIdentifiers() {
        let responseID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let response = TickerUserResponse(
            id: responseID,
            actionID: "approve",
            actionLabel: "Aprovar variante",
            inputText: "Pode seguir com a variante A",
            selectedVariantID: "a",
            respondedAt: Self.t0
        )
        let state = TickerInteractionState(
            interactionID: "int_veto_demo_42",
            status: .responded,
            actions: [TickerCardAction(id: "approve", label: "Aprovar variante", style: .primary)],
            response: response
        )
        let item = TickerItem(
            text: "Revisão visual da faixa de entrega",
            details: "Qual variante fica mais clara no modo Vidro?",
            source: "Codex",
            interaction: state
        )

        let copied = TickerDeliveryContextClipboard.text(for: item, state: state, response: response)
        #expect(copied.contains("Headline: Revisão visual da faixa de entrega"))
        #expect(copied.contains("Pergunta: Qual variante fica mais clara no modo Vidro?"))
        #expect(copied.contains("Resposta: Aprovar variante · variante a · “Pode seguir com a variante A”"))
        #expect(copied.contains("interaction_id=int_veto_demo_42"))
        #expect(copied.contains("response_id=11111111-2222-3333-4444-555555555555"))
        #expect(copied.contains("\"selected_variant_id\":\"a\""))
    }

    // MARK: - Design System Tokens, Contrast (R18) & SF Symbols

    @Test("Every DeliveryTone passes WCAG >= 4.5:1 on badges, Obsidian surfaces, and Vidro/Fosco/Sólido glass")
    func deliveryTonesPassWCAGAndR18() {
        let white = MiniBoxTheme.SRGB(r: 1, g: 1, b: 1)
        let black = MiniBoxTheme.SRGB(r: 0, g: 0, b: 0)

        for tone in MiniBoxTheme.DeliveryTone.allCases {
            let style = MiniBoxTheme.VetoGlass.deliveryToneStyle(for: tone)

            // 1. Valid SF Symbol
            #expect(
                NSImage(systemSymbolName: style.symbolName, accessibilityDescription: nil) != nil,
                "DeliveryTone.\(tone.rawValue) symbol '\(style.symbolName)' must be a valid macOS SF Symbol"
            )

            // 2. Badge contrast >= 4.5:1
            #expect(
                style.badgeContrastRatio >= 4.5,
                "DeliveryTone.\(tone.rawValue) badge (\(style.badgeInk.hex) on \(style.badgeFill.hex)) must be >= 4.5:1, got \(style.badgeContrastRatio)"
            )

            // 3. Ink contrast on every Obsidian surface
            for surface in MiniBoxTheme.Obsidian.RGB.surfaces {
                let ratio = MiniBoxTheme.wcagContrastRatio(style.ink, surface.color)
                #expect(
                    ratio >= 4.5,
                    "DeliveryTone.\(tone.rawValue) ink \(style.ink.hex) on Obsidian.\(surface.name) must be >= 4.5:1, got \(ratio)"
                )
            }

            // 4. Ink contrast across Vidro, Fosco and Sólido over white and black desktops (bare pane + row card + popover)
            for step in MiniBoxTransparency.allCases {
                let level = step.level
                for desktop in [white, black] {
                    for (idx, stop) in MiniBoxTheme.VetoGlass.paneStops.enumerated() {
                        let paneSeen = MiniBoxAppearanceMath.seen(stop.color, opacity: stop.opacity, level: level, over: desktop)
                        let paneRatio = MiniBoxTheme.wcagContrastRatio(style.ink, paneSeen)
                        #expect(
                            paneRatio >= 4.5,
                            "\(step.title): DeliveryTone.\(tone.rawValue) ink \(style.ink.hex) on pane[\(idx)] over \(desktop.hex) = \(paneRatio)"
                        )
                        let rowSeen = MiniBoxAppearanceMath.blend(
                            MiniBoxTheme.VetoGlass.rowSRGB,
                            over: paneSeen,
                            opacity: MiniBoxTheme.VetoGlass.rowOpacity
                        )
                        let rowRatio = MiniBoxTheme.wcagContrastRatio(style.ink, rowSeen)
                        #expect(
                            rowRatio >= 4.5,
                            "\(step.title): DeliveryTone.\(tone.rawValue) ink \(style.ink.hex) on VetoGlass.row[\(idx)] over \(desktop.hex) = \(rowRatio)"
                        )
                    }
                }
            }
        }

        // R18 explicit checks:
        // - queued is calm blue, never red
        let queued = MiniBoxTheme.VetoGlass.deliveryToneStyle(for: .queued)
        #expect(queued.ink.b > queued.ink.r && queued.dot.b > queued.dot.r && queued.badgeFill.b > queued.badgeFill.r)

        // - attention pairs dark ink (#071013) with amber fill, never white text
        let attention = MiniBoxTheme.VetoGlass.deliveryToneStyle(for: .attention)
        #expect(attention.badgeInk == MiniBoxTheme.Obsidian.RGB.darkInk)
        #expect(attention.badgeContrastRatio >= 7.0)
        #expect(MiniBoxTheme.wcagContrastRatio(white, attention.badgeFill) < 4.5)

        // Recovery button ActionRoles pass WCAG >= 4.5:1
        for role in [MiniBoxTheme.ActionRole.warning, .secondary, .positive] {
            #expect(MiniBoxTheme.actionToken(for: role).contrastRatio >= 4.5)
        }
    }

    @Test("Every evaluated phase emits a valid macOS SF Symbol")
    func allPhaseSymbolsAreValid() {
        let samples = Self.inventedPhaseEvaluations()
        for sample in samples {
            #expect(
                NSImage(systemSymbolName: sample.evaluation.symbolName, accessibilityDescription: nil) != nil,
                "Phase \(sample.id) symbol '\(sample.evaluation.symbolName)' must be valid"
            )
        }
    }

    // MARK: - View layout & responsive width checks

    @MainActor
    @Test("TickerDeliveryTrack wraps to sentence only below 260 pt and shows recovery actions only at unclaimed")
    func trackLayoutAndEscalationVisibility() throws {
        let samples = Self.inventedPhaseEvaluations()
        let queued = try #require(samples.first { $0.id == "queued" }).evaluation
        let unclaimed = try #require(samples.first { $0.id == "unclaimed" }).evaluation

        func renderSize(_ view: some View, width: CGFloat) throws -> CGSize {
            let renderer = ImageRenderer(
                content: view
                    .frame(width: width)
                    .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1.0, density: .balanced))
                    .environment(\.colorScheme, .dark)
            )
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            return CGSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
        }

        // Below 260 pt wraps to sentence only (shorter than 280 pt which includes the 5-step rail).
        let narrow = try renderSize(TickerDeliveryTrack(evaluation: queued), width: 220)
        let compactWithTrack = try renderSize(TickerDeliveryTrack(evaluation: queued), width: 280)
        let wideWithTrack = try renderSize(TickerDeliveryTrack(evaluation: queued), width: 420)
        #expect(compactWithTrack.height > narrow.height + 12, "280 pt (\(compactWithTrack.height)) should show 5-step rail unlike 220 pt (\(narrow.height))")
        #expect(wideWithTrack.width == 420)

        // Before deadline (`queued`), passing recovery closures must NOT render recovery buttons.
        let queuedPlain = try renderSize(TickerDeliveryTrack(evaluation: queued), width: 420)
        let queuedWithClosures = try renderSize(
            TickerDeliveryTrack(evaluation: queued, onWake: {}, onReroute: {}, onCopy: {}),
            width: 420
        )
        #expect(abs(queuedPlain.height - queuedWithClosures.height) < 1, "Queued must hide recovery actions before deadline")

        // At `unclaimed`, recovery buttons appear and increase height over plain unclaimed.
        let unclaimedPlain = try renderSize(TickerDeliveryTrack(evaluation: unclaimed), width: 420)
        let unclaimedWithButtons = try renderSize(
            TickerDeliveryTrack(evaluation: unclaimed, onWake: {}, onReroute: nil, onCopy: {}),
            width: 420
        )
        #expect(unclaimedWithButtons.height > unclaimedPlain.height + 20, "Unclaimed must display recovery actions")
    }

    // MARK: - Env-gated render-compare PNG export (VETO_RENDER=1)

    @MainActor
    @Test("Render-compare PNGs for every phase across widths and Vidro/Fosco/Sólido (env VETO_RENDER=1)")
    func renderComparePNGs() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["VETO_RENDER"] == "1" else { return }

        let outputDir: URL
        if let custom = env["VETO_RENDER_DIR"], !custom.isEmpty {
            outputDir = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            outputDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("veto-delivery-render-compare", isDirectory: true)
        }
        let phasesDir = outputDir.appendingPathComponent("phases", isDirectory: true)
        try FileManager.default.createDirectory(at: phasesDir, withIntermediateDirectories: true)

        let samples = Self.inventedPhaseEvaluations()
        let widths: [CGFloat] = [280, 420, 640]
        var written: [String] = []

        func writePNG(_ view: some View, to url: URL) throws {
            let renderer = ImageRenderer(
                content: view
                    .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1.0, density: .balanced))
                    .environment(\.miniboxShellNativeBlur, false)
                    .environment(\.colorScheme, .dark)
            )
            renderer.scale = 2
            let cgImage = try #require(renderer.cgImage)
            let rep = NSBitmapImageRep(cgImage: cgImage)
            let data = try #require(rep.representation(using: .png, properties: [:]))
            try data.write(to: url, options: .atomic)
            written.append(url.path)
        }

        // 1. Before / After comparison board (old grey "Não entregue..." vs new 5.1 phases + reroute + persistent bar row)
        let queuedEval = try #require(samples.first { $0.id == "queued" }).evaluation
        let wakingQueuedEval = try #require(samples.first { $0.id == "waking-queued" }).evaluation
        let deliveredEval = try #require(samples.first { $0.id == "delivered" }).evaluation
        let unclaimedEval = try #require(samples.first { $0.id == "unclaimed" }).evaluation
        let demoSessions = [TickerRerouteSession(principalID: "local:codex-demo", lastSeen: Self.t0)]

        let beforeAfterBoard = VStack(alignment: .leading, spacing: 18) {
            Text("Veto 2-Way Gen 5.1 · Antes vs Depois (Vidro · 280 / 420 / 640 pt)")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(MiniBoxTheme.VetoGlass.primary)
            ForEach(widths, id: \.self) { width in
                VStack(alignment: .leading, spacing: 8) {
                    Text("Largura \(Int(width)) pt")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(MiniBoxTheme.VetoGlass.tertiary)
                    VStack(alignment: .leading, spacing: 10) {
                        Self.labeledSection("ANTES (Gen 4 · RC2)") {
                            Self.legacyBeforeLine()
                                .frame(width: width, alignment: .leading)
                        }
                        Self.labeledSection("DEPOIS · Na fila (12 s · leitura ainda não confirmada)") {
                            TickerDeliveryTrack(evaluation: queuedEval, onWake: {}, onCopy: {})
                                .frame(width: width, alignment: .leading)
                        }
                        Self.labeledSection("DEPOIS · IA ocupada (aviso na fila do T3)") {
                            TickerDeliveryTrack(evaluation: wakingQueuedEval, onWake: {}, onCopy: {})
                                .frame(width: width, alignment: .leading)
                        }
                        Self.labeledSection("DEPOIS · Entregue ao ouvinte (azul calmo, nunca verde)") {
                            TickerDeliveryTrack(evaluation: deliveredEval, onWake: {}, onCopy: {})
                                .frame(width: width, alignment: .leading)
                        }
                        Self.labeledSection("DEPOIS · Ninguém buscou (2 min · com reenvio para sessão ativa)") {
                            TickerDeliveryTrack(
                                evaluation: unclaimedEval,
                                rerouteSessions: demoSessions,
                                onWake: {},
                                onRerouteToSession: { _ in },
                                onCopy: {}
                            )
                            .frame(width: width, alignment: .leading)
                        }
                        Self.labeledSection("DEPOIS · Linha persistente de atenção na barra (pós-120 s)") {
                            TickerOverdueAttentionRow(
                                source: "Agente Demo",
                                evaluation: unclaimedEval,
                                extraCount: 1,
                                compact: false,
                                onOpen: {},
                                onDismiss: {}
                            )
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(MiniBoxTheme.VetoGlass.row, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous))
                            .frame(width: width, alignment: .leading)
                        }
                    }
                }
            }
        }
        .padding(20)
        .background { Self.glassStage(step: .glass) }
        try writePNG(beforeAfterBoard, to: outputDir.appendingPathComponent("before-after-compare.png"))

        // 2. Full generation-5.1 + legacy sheets at 280, 420 and 640 pt across Vidro, Fosco and Sólido
        for step in MiniBoxTransparency.allCases {
            for width in widths {
                let sheet = Self.allPhasesSheet(
                    title: "Gen 5.1 · Todas as fases · \(Int(width)) pt · \(step.title)",
                    samples: samples,
                    rerouteSessions: demoSessions,
                    width: width,
                    step: step
                )
                try writePNG(sheet, to: outputDir.appendingPathComponent("all-phases-\(Int(width))pt-\(step.rawValue).png"))
            }
        }

        // 3. Side-by-side Vidro vs Fosco vs Sólido comparison across key 5.1 phases at 280, 420 and 640 pt
        let keySamples = samples.filter {
            ["waking-queued", "delivered", "unclaimed", "received", "failed"].contains($0.id)
        }
        for width in widths {
            let glassCompare = VStack(alignment: .leading, spacing: 16) {
                Text("Gen 5.1 · Vidro vs Fosco vs Sólido · \(Int(width)) pt")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.primary)
                HStack(alignment: .top, spacing: 14) {
                    ForEach(MiniBoxTransparency.allCases) { step in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(step.title)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(MiniBoxTheme.VetoGlass.primary)
                            ForEach(keySamples, id: \.id) { sample in
                                TickerDeliveryTrack(
                                    evaluation: sample.evaluation,
                                    rerouteSessions: sample.evaluation.needsEscalation ? demoSessions : [],
                                    onWake: sample.evaluation.needsEscalation ? {} : nil,
                                    onRerouteToSession: sample.evaluation.needsEscalation ? { _ in } : nil,
                                    onCopy: sample.evaluation.needsEscalation ? {} : nil
                                )
                                .frame(width: width, alignment: .leading)
                            }
                        }
                        .padding(14)
                        .background { Self.glassStage(step: step) }
                        .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous))
                    }
                }
            }
            .padding(18)
            .background(MiniBoxTheme.Obsidian.void)
            try writePNG(glassCompare, to: outputDir.appendingPathComponent("glass-modes-\(Int(width))pt.png"))
        }

        // 4. Narrow width (< 260 pt) wrap check: 220 pt vs 280 pt
        let narrowWrap = HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text("220 pt (< 260 pt · só frase)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.tertiary)
                TickerDeliveryTrack(evaluation: deliveredEval)
                    .frame(width: 220, alignment: .leading)
                TickerDeliveryTrack(
                    evaluation: unclaimedEval,
                    rerouteSessions: demoSessions,
                    onWake: {},
                    onRerouteToSession: { _ in },
                    onCopy: {}
                )
                .frame(width: 220, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("280 pt (>= 260 pt · trilha com horários)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.tertiary)
                TickerDeliveryTrack(evaluation: deliveredEval)
                    .frame(width: 280, alignment: .leading)
                TickerDeliveryTrack(
                    evaluation: unclaimedEval,
                    rerouteSessions: demoSessions,
                    onWake: {},
                    onRerouteToSession: { _ in },
                    onCopy: {}
                )
                .frame(width: 280, alignment: .leading)
            }
        }
        .padding(18)
        .background { Self.glassStage(step: .glass) }
        try writePNG(narrowWrap, to: outputDir.appendingPathComponent("narrow-wrap-220-vs-280pt.png"))

        // 5. Individual PNG per phase × 3 widths (plus legacy old line & overdue bar row at 3 widths)
        for width in widths {
            let legacyCard = Self.legacyBeforeLine()
                .frame(width: width, alignment: .leading)
                .padding(12)
                .background { Self.glassStage(step: .glass) }
            try writePNG(legacyCard, to: phasesDir.appendingPathComponent("old-nao-entregue-\(Int(width))pt.png"))

            let overdueRowCard = TickerOverdueAttentionRow(
                source: "Agente Demo",
                evaluation: unclaimedEval,
                extraCount: 0,
                compact: false,
                onOpen: {},
                onDismiss: {}
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(MiniBoxTheme.VetoGlass.row, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous))
            .frame(width: width, alignment: .leading)
            .padding(12)
            .background { Self.glassStage(step: .glass) }
            try writePNG(overdueRowCard, to: phasesDir.appendingPathComponent("overdue-bar-row-\(Int(width))pt.png"))

            for sample in samples {
                let isEscalated = sample.evaluation.needsEscalation
                let card = TickerDeliveryTrack(
                    evaluation: sample.evaluation,
                    rerouteSessions: isEscalated ? demoSessions : [],
                    rerouteFeedback: sample.id == "unclaimed-after-handoff"
                        ? TickerRerouteFeedback.evaluate(succeeded: false, targetPrincipalID: "local:codex-demo")
                        : nil,
                    onWake: isEscalated ? {} : nil,
                    onRerouteToSession: isEscalated ? { _ in } : nil,
                    onCopy: isEscalated ? {} : nil
                )
                .frame(width: width, alignment: .leading)
                .padding(12)
                .background { Self.glassStage(step: .glass) }
                try writePNG(card, to: phasesDir.appendingPathComponent("\(sample.id)-\(Int(width))pt.png"))
            }
        }

        #expect(!written.isEmpty)
        print("VETO_RENDER_DIR=\(outputDir.path)")
        for path in written {
            print("VETO_RENDER_PNG=\(path)")
        }
    }

    // MARK: - Invented fixtures & render helpers

    private struct PhaseSample {
        let id: String
        let title: String
        let evaluation: TickerDeliveryPhase.Evaluation
    }

    private static func inventedPhaseEvaluations() -> [PhaseSample] {
        let sender = "Agente Demo"
        let wakeAt = t0.addingTimeInterval(1)
        let deliveredAt = t0.addingTimeInterval(1)
        let receivedAt = t0.addingTimeInterval(3)
        let doneAt = t0.addingTimeInterval(19)
        let nextRetry = t0.addingTimeInterval(300)

        return [
            PhaseSample(
                id: "sent",
                title: "Enviado",
                evaluation: TickerDeliveryPhase.evaluate(
                    TickerDeliveryFacts(sender: sender, status: .responded, respondedAt: t0),
                    now: t0.addingTimeInterval(1),
                    timeZone: utc
                )
            ),
            PhaseSample(
                id: "queued",
                title: "Na fila (leitura ainda não confirmada)",
                evaluation: TickerDeliveryPhase.evaluate(
                    TickerDeliveryFacts(sender: sender, status: .responded, respondedAt: t0),
                    now: t0.addingTimeInterval(12),
                    timeZone: utc
                )
            ),
            PhaseSample(
                id: "waking-started",
                title: "Chamando no T3 (started)",
                evaluation: TickerDeliveryPhase.evaluate(
                    TickerDeliveryFacts(
                        sender: sender,
                        status: .responded,
                        respondedAt: t0,
                        wakeRequestedAt: wakeAt,
                        wakeResult: "started",
                        wakeAttempts: 1,
                        nextRecoveryAt: t0.addingTimeInterval(60)
                    ),
                    now: t0.addingTimeInterval(5),
                    timeZone: utc
                )
            ),
            PhaseSample(
                id: "waking-queued",
                title: "IA ocupada (aviso na fila do T3)",
                evaluation: TickerDeliveryPhase.evaluate(
                    TickerDeliveryFacts(
                        sender: sender,
                        status: .responded,
                        respondedAt: t0,
                        wakeRequestedAt: wakeAt,
                        wakeResult: "queued",
                        wakeAttempts: 1
                    ),
                    now: t0.addingTimeInterval(5),
                    timeZone: utc
                )
            ),
            PhaseSample(
                id: "waking-refused",
                title: "Aviso recusado no T3 (pedido pendente)",
                evaluation: TickerDeliveryPhase.evaluate(
                    TickerDeliveryFacts(
                        sender: sender,
                        status: .responded,
                        respondedAt: t0,
                        wakeRequestedAt: wakeAt,
                        wakeResult: "refused_pending_request",
                        wakeAttempts: 1
                    ),
                    now: t0.addingTimeInterval(5),
                    timeZone: utc
                )
            ),
            PhaseSample(
                id: "waking-failed",
                title: "Falha ao chamar no T3",
                evaluation: TickerDeliveryPhase.evaluate(
                    TickerDeliveryFacts(
                        sender: sender,
                        status: .responded,
                        respondedAt: t0,
                        wakeRequestedAt: wakeAt,
                        wakeResult: "failed",
                        wakeAttempts: 1,
                        nextRecoveryAt: t0.addingTimeInterval(60)
                    ),
                    now: t0.addingTimeInterval(5),
                    timeZone: utc
                )
            ),
            PhaseSample(
                id: "delivered",
                title: "Entregue ao ouvinte · leitura pendente (azul calmo)",
                evaluation: TickerDeliveryPhase.evaluate(
                    TickerDeliveryFacts(
                        sender: sender,
                        status: .responded,
                        respondedAt: t0,
                        deliveredAt: deliveredAt,
                        deliveredVia: "inbox_wait"
                    ),
                    now: t0.addingTimeInterval(10),
                    timeZone: utc
                )
            ),
            PhaseSample(
                id: "unclaimed",
                title: "Ninguém buscou (com reenvio)",
                evaluation: TickerDeliveryPhase.evaluate(
                    TickerDeliveryFacts(
                        sender: sender,
                        status: .responded,
                        respondedAt: t0,
                        nextRecoveryAt: nextRetry
                    ),
                    now: t0.addingTimeInterval(120),
                    timeZone: utc
                )
            ),
            PhaseSample(
                id: "unclaimed-after-handoff",
                title: "Escalonado após entrega ao ouvinte (sem recibo)",
                evaluation: TickerDeliveryPhase.evaluate(
                    TickerDeliveryFacts(
                        sender: sender,
                        status: .responded,
                        respondedAt: t0,
                        deliveredAt: deliveredAt,
                        deliveredVia: "inbox_wait",
                        nextRecoveryAt: nextRetry,
                        redeliveryCount: 1
                    ),
                    now: t0.addingTimeInterval(75),
                    timeZone: utc
                )
            ),
            PhaseSample(
                id: "received",
                title: "Recebido (verde · confirmado pelo agente)",
                evaluation: TickerDeliveryPhase.evaluate(
                    TickerDeliveryFacts(
                        sender: sender,
                        status: .responded,
                        respondedAt: t0,
                        deliveredAt: deliveredAt,
                        deliveredVia: "t3",
                        receiptPhase: .received,
                        receiptAt: receivedAt,
                        declaredByAgent: true
                    ),
                    now: t0.addingTimeInterval(10),
                    timeZone: utc
                )
            ),
            PhaseSample(
                id: "completed",
                title: "Feito (horário desconhecido como —)",
                evaluation: TickerDeliveryPhase.evaluate(
                    TickerDeliveryFacts(
                        sender: sender,
                        status: .responded,
                        respondedAt: t0,
                        deliveredAt: deliveredAt,
                        deliveredVia: "t3",
                        receiptPhase: .completed,
                        receiptAt: doneAt,
                        receiptDetail: "Variante A aplicada no build demo",
                        declaredByAgent: true
                    ),
                    now: doneAt.addingTimeInterval(5),
                    timeZone: utc
                )
            ),
            PhaseSample(
                id: "failed",
                title: "Falhou",
                evaluation: TickerDeliveryPhase.evaluate(
                    TickerDeliveryFacts(
                        sender: sender,
                        status: .responded,
                        respondedAt: t0,
                        deliveredAt: deliveredAt,
                        deliveredVia: "mcp_inbox",
                        receiptPhase: .failed,
                        receiptAt: doneAt,
                        receiptDetail: "Falha simulada no passo de verificação",
                        declaredByAgent: true
                    ),
                    now: doneAt.addingTimeInterval(5),
                    timeZone: utc
                )
            ),
        ]
    }

    /// Simulates a bright synthetic desktop behind `MiniBoxGlassBackdrop` so Vidro, Fosco and Sólido render distinctly offscreen.
    @MainActor
    private static func glassStage(step: MiniBoxTransparency) -> some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.85, green: 0.90, blue: 0.98),
                    Color(red: 0.65, green: 0.78, blue: 0.94),
                    Color(red: 0.92, green: 0.84, blue: 0.78),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            MiniBoxGlassBackdrop(.window, blurs: false)
                .environment(\.miniboxAppearanceLevel, step.level)
        }
    }

    /// Faithful reproduction of the generation-4 line Tiago saw ("Não entregue. Local Agent não está ouvindo agora").
    @MainActor
    private static func legacyBeforeLine() -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(MiniBoxTheme.VetoGlass.amber)
                    .frame(width: 7, height: 7)
                Text("Não entregue. Local Agent não está ouvindo agora")
                    .font(.system(size: 12))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Text("Encaminhar ao T3")
                    .font(.system(size: 12))
                    .foregroundStyle(MiniBoxTheme.actionToken(for: .positive).foregroundColor)
                Text("Copiar para a IA")
                    .font(.system(size: 12))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.metric)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MiniBoxTheme.VetoGlass.row, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous))
    }

    @MainActor
    private static func labeledSection<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(MiniBoxTheme.VetoGlass.tertiary)
            content()
        }
    }

    @MainActor
    private static func allPhasesSheet(
        title: String,
        samples: [PhaseSample],
        rerouteSessions: [TickerRerouteSession],
        width: CGFloat,
        step: MiniBoxTransparency
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(MiniBoxTheme.VetoGlass.primary)

            labeledSection("ANTES · Gen 4 (removido)") {
                legacyBeforeLine()
                    .frame(width: width, alignment: .leading)
            }

            ForEach(samples, id: \.id) { sample in
                let isEscalated = sample.evaluation.needsEscalation
                labeledSection(sample.title) {
                    TickerDeliveryTrack(
                        evaluation: sample.evaluation,
                        rerouteSessions: isEscalated ? rerouteSessions : [],
                        rerouteFeedback: sample.id == "unclaimed-after-handoff"
                            ? TickerRerouteFeedback.evaluate(succeeded: false, targetPrincipalID: "local:codex-demo")
                            : nil,
                        onWake: isEscalated ? {} : nil,
                        onRerouteToSession: isEscalated ? { _ in } : nil,
                        onCopy: isEscalated ? {} : nil
                    )
                    .frame(width: width, alignment: .leading)
                }
            }
        }
        .padding(18)
        .background { glassStage(step: step) }
    }
}
