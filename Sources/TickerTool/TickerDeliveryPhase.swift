import Foundation
import MiniBoxCore

/// Pure inputs needed to derive one truthful delivery phase for an interactive Radar card.
public struct TickerDeliveryFacts: Equatable, Sendable {
    public var sender: String
    public var status: TickerInteractionStatus
    public var expiresAt: Date?
    public var respondedAt: Date?
    public var asksForContext: Bool
    public var deliveredAt: Date?
    public var deliveredVia: String?
    public var receiptPhase: TickerAgentReceiptPhase?
    public var receiptAt: Date?
    public var receiptDetail: String?
    public var declaredByAgent: Bool
    public var wakeRequestedAt: Date?
    public var hasLiveListener: Bool
    public var persistenceError: String?
    public var deliveryError: String?

    public init(
        sender: String = "IA",
        status: TickerInteractionStatus = .responded,
        expiresAt: Date? = nil,
        respondedAt: Date? = nil,
        asksForContext: Bool = false,
        deliveredAt: Date? = nil,
        deliveredVia: String? = nil,
        receiptPhase: TickerAgentReceiptPhase? = nil,
        receiptAt: Date? = nil,
        receiptDetail: String? = nil,
        declaredByAgent: Bool = false,
        wakeRequestedAt: Date? = nil,
        hasLiveListener: Bool = false,
        persistenceError: String? = nil,
        deliveryError: String? = nil
    ) {
        let trimmedSender = sender.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sender = trimmedSender.isEmpty ? "IA" : trimmedSender
        self.status = status
        self.expiresAt = expiresAt
        self.respondedAt = respondedAt
        self.asksForContext = asksForContext
        self.deliveredAt = deliveredAt
        let trimmedVia = deliveredVia?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.deliveredVia = (trimmedVia?.isEmpty == false) ? trimmedVia : nil
        self.receiptPhase = receiptPhase
        self.receiptAt = receiptAt
        let trimmedDetail = receiptDetail?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.receiptDetail = (trimmedDetail?.isEmpty == false) ? trimmedDetail : nil
        self.declaredByAgent = declaredByAgent
        self.wakeRequestedAt = wakeRequestedAt
        self.hasLiveListener = hasLiveListener
        let trimmedPersist = persistenceError?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.persistenceError = (trimmedPersist?.isEmpty == false) ? trimmedPersist : nil
        let trimmedDeliveryErr = deliveryError?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.deliveryError = (trimmedDeliveryErr?.isEmpty == false) ? trimmedDeliveryErr : nil
    }

    /// Adapter from `TickerInteractionState` into pure delivery facts.
    public init(
        state: TickerInteractionState,
        hasLiveListener: Bool,
        sender: String? = nil,
        persistenceError: String? = nil
    ) {
        let explicitSender = sender?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackSender = state.provenance.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSender = (explicitSender?.isEmpty == false)
            ? explicitSender!
            : (fallbackSender.isEmpty ? "IA" : fallbackSender)

        self.init(
            sender: resolvedSender,
            status: state.effectiveStatus,
            expiresAt: state.expiresAt,
            respondedAt: state.response?.respondedAt,
            asksForContext: state.response?.asksForContext ?? false,
            deliveredAt: state.deliveredToAgentAt,
            deliveredVia: state.deliveredVia,
            receiptPhase: state.agentReceipt?.phase,
            receiptAt: state.agentReceipt?.updatedAt,
            receiptDetail: state.agentReceipt?.detail,
            declaredByAgent: state.agentReceipt?.declaredByAgent ?? false,
            wakeRequestedAt: state.wakeRequestedAt,
            hasLiveListener: hasLiveListener,
            persistenceError: persistenceError,
            deliveryError: state.deliveryError
        )
    }
}

/// Exact timestamps recorded for each reached milestone of a delivery lifecycle.
public struct TickerDeliveryTimestamps: Equatable, Sendable {
    public var sentAt: Date?
    public var queuedAt: Date?
    public var wakingAt: Date?
    public var deliveredAt: Date?
    public var receivedAt: Date?
    public var completedAt: Date?
    public var failedAt: Date?

    public init(
        sentAt: Date? = nil,
        queuedAt: Date? = nil,
        wakingAt: Date? = nil,
        deliveredAt: Date? = nil,
        receivedAt: Date? = nil,
        completedAt: Date? = nil,
        failedAt: Date? = nil
    ) {
        self.sentAt = sentAt
        self.queuedAt = queuedAt
        self.wakingAt = wakingAt
        self.deliveredAt = deliveredAt
        self.receivedAt = receivedAt
        self.completedAt = completedAt
        self.failedAt = failedAt
    }
}

/// One step on the 5-step delivery track: Enviado → Na fila → Entregue → Recebido → Feito.
public struct TickerDeliveryStep: Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Equatable, Hashable, Sendable {
        case sent
        case queued
        case delivered
        case received
        case finished
    }

    public enum State: Equatable, Sendable {
        case upcoming
        case reached
        case current
    }

    public let id: Kind
    public let label: String
    public let state: State
    public let timestamp: Date?
    public let formattedTime: String?

    public var isReached: Bool { state != .upcoming }

    public init(
        id: Kind,
        label: String,
        state: State,
        timestamp: Date?,
        formattedTime: String?
    ) {
        self.id = id
        self.label = label
        self.state = state
        self.timestamp = timestamp
        self.formattedTime = formattedTime
    }
}

/// Generation-5 single delivery phase per interactive card answer (docs/specs/2026-12-14-veto-2way-protocol-v5.md §3.1).
public enum TickerDeliveryPhase: String, CaseIterable, Equatable, Hashable, Sendable {
    case pending
    case expired
    case cancelled
    case sent
    case queued
    case waking
    case unclaimed
    case delivered
    case received
    case completed
    case failed

    /// Complete evaluated view-model returned by `TickerDeliveryPhase.evaluate`.
    public struct Evaluation: Equatable, Sendable {
        public let phase: TickerDeliveryPhase
        public let tone: MiniBoxTheme.DeliveryTone
        public let text: String
        public let steps: [TickerDeliveryStep]
        public let timestamps: TickerDeliveryTimestamps
        public let symbolName: String
        public let showsTrack: Bool
        public let needsEscalation: Bool
        public let needsPeriodicRefresh: Bool
        public let refreshInterval: TimeInterval
        public let transportNote: String?

        public init(
            phase: TickerDeliveryPhase,
            tone: MiniBoxTheme.DeliveryTone,
            text: String,
            steps: [TickerDeliveryStep],
            timestamps: TickerDeliveryTimestamps,
            symbolName: String,
            showsTrack: Bool,
            needsEscalation: Bool,
            needsPeriodicRefresh: Bool,
            refreshInterval: TimeInterval,
            transportNote: String? = nil
        ) {
            self.phase = phase
            self.tone = tone
            self.text = text
            self.steps = steps
            self.timestamps = timestamps
            self.symbolName = symbolName
            self.showsTrack = showsTrack
            self.needsEscalation = needsEscalation
            self.needsPeriodicRefresh = needsPeriodicRefresh
            self.refreshInterval = refreshInterval
            self.transportNote = transportNote
        }
    }

    /// Seconds immediately after persisting an answer during which it reads "Enviado · HH:mm:ss".
    public static let sentWindow: TimeInterval = 3
    /// Seconds after a post-deadline manual wake during which it shows "Chamando a IA no T3" before re-escalating.
    public static let manualWakeWindow: TimeInterval = 15

    /// Pure derivation of the delivery phase, pt-BR sentence, exact step timestamps, and contrast-verified tone.
    /// The phrase "Não entregue" is emitted ONLY when `facts.persistenceError` is present (answer failed to persist).
    public static func evaluate(
        _ facts: TickerDeliveryFacts,
        now: Date = Date(),
        escalateAfter: TimeInterval = 60,
        timeZone: TimeZone = .current
    ) -> Evaluation {
        // 1. Persistence failure: the only case where the answer was not safely stored.
        if let persistErr = facts.persistenceError {
            let stamps = TickerDeliveryTimestamps(failedAt: now)
            let steps = buildSteps(
                phase: .failed,
                persistenceFailed: true,
                timestamps: stamps,
                timeZone: timeZone
            )
            return Evaluation(
                phase: .failed,
                tone: .failed,
                text: "Não entregue · \(persistErr)",
                steps: steps,
                timestamps: stamps,
                symbolName: MiniBoxTheme.DeliveryTone.failed.symbolName,
                showsTrack: facts.status == .responded || facts.respondedAt != nil,
                needsEscalation: false,
                needsPeriodicRefresh: false,
                refreshInterval: 0
            )
        }

        // 2. Open, expired, or cancelled question states (no answer persisted yet).
        if facts.status != .responded && facts.respondedAt == nil {
            switch facts.status {
            case .pending, .viewed:
                if let exp = facts.expiresAt, exp <= now {
                    return Evaluation(
                        phase: .expired,
                        tone: .info,
                        text: "Esta pergunta expirou. Você ainda pode escrever para \(facts.sender)",
                        steps: [],
                        timestamps: TickerDeliveryTimestamps(),
                        symbolName: "clock.badge.exclamationmark",
                        showsTrack: false,
                        needsEscalation: false,
                        needsPeriodicRefresh: false,
                        refreshInterval: 0
                    )
                }
                let until = facts.expiresAt.map { " · expira " + remaining(until: $0, now: now) } ?? ""
                if facts.hasLiveListener {
                    return Evaluation(
                        phase: .pending,
                        tone: .live,
                        text: "\(facts.sender) espera sua resposta agora\(until)",
                        steps: [],
                        timestamps: TickerDeliveryTimestamps(),
                        symbolName: "dot.radiowaves.left.and.right",
                        showsTrack: false,
                        needsEscalation: false,
                        needsPeriodicRefresh: facts.expiresAt != nil,
                        refreshInterval: 5
                    )
                }
                return Evaluation(
                    phase: .pending,
                    tone: .info,
                    text: "\(facts.sender) recebe sua resposta quando voltar\(until)",
                    steps: [],
                    timestamps: TickerDeliveryTimestamps(),
                    symbolName: "clock",
                    showsTrack: false,
                    needsEscalation: false,
                    needsPeriodicRefresh: facts.expiresAt != nil,
                    refreshInterval: 5
                )
            case .expired:
                return Evaluation(
                    phase: .expired,
                    tone: .info,
                    text: "Esta pergunta expirou. Você ainda pode escrever para \(facts.sender)",
                    steps: [],
                    timestamps: TickerDeliveryTimestamps(),
                    symbolName: "clock.badge.exclamationmark",
                    showsTrack: false,
                    needsEscalation: false,
                    needsPeriodicRefresh: false,
                    refreshInterval: 0
                )
            case .cancelled:
                return Evaluation(
                    phase: .cancelled,
                    tone: .info,
                    text: "\(facts.sender) encerrou esta pergunta",
                    steps: [],
                    timestamps: TickerDeliveryTimestamps(),
                    symbolName: "xmark.circle",
                    showsTrack: false,
                    needsEscalation: false,
                    needsPeriodicRefresh: false,
                    refreshInterval: 0
                )
            case .responded:
                break
            }
        }

        // 3. Stored answer lifecycle.
        let sentAt = facts.respondedAt ?? now
        let queuedAt = sentAt
        let deadline = max(0, escalateAfter)
        let elapsed = max(0, now.timeIntervalSince(sentAt))

        // 3a. Agent reported completion.
        if facts.receiptPhase == .completed {
            let doneAt = facts.receiptAt ?? facts.deliveredAt ?? sentAt
            let deliveredAt = facts.deliveredAt ?? doneAt
            let stamps = TickerDeliveryTimestamps(
                sentAt: sentAt,
                queuedAt: queuedAt,
                wakingAt: facts.wakeRequestedAt,
                deliveredAt: deliveredAt,
                receivedAt: facts.receiptAt ?? deliveredAt,
                completedAt: doneAt
            )
            let text: String
            if let detail = facts.receiptDetail {
                text = "Feito · \(detail)"
            } else if facts.asksForContext {
                text = "Feito · \(facts.sender) respondeu"
            } else {
                text = "Feito · \(clock(doneAt, timeZone: timeZone))"
            }
            return Evaluation(
                phase: .completed,
                tone: .done,
                text: text,
                steps: buildSteps(phase: .completed, persistenceFailed: false, timestamps: stamps, timeZone: timeZone),
                timestamps: stamps,
                symbolName: MiniBoxTheme.DeliveryTone.done.symbolName,
                showsTrack: true,
                needsEscalation: false,
                needsPeriodicRefresh: false,
                refreshInterval: 0
            )
        }

        // 3b. Agent reported failure.
        if facts.receiptPhase == .failed {
            let failedAt = facts.receiptAt ?? now
            let deliveredAt = facts.deliveredAt ?? failedAt
            let stamps = TickerDeliveryTimestamps(
                sentAt: sentAt,
                queuedAt: queuedAt,
                wakingAt: facts.wakeRequestedAt,
                deliveredAt: deliveredAt,
                receivedAt: facts.declaredByAgent ? (facts.receiptAt ?? deliveredAt) : facts.deliveredAt,
                failedAt: failedAt
            )
            let text: String
            if let detail = facts.receiptDetail {
                text = "Falhou · \(detail)"
            } else {
                text = "Falhou · \(clock(failedAt, timeZone: timeZone))"
            }
            return Evaluation(
                phase: .failed,
                tone: .failed,
                text: text,
                steps: buildSteps(phase: .failed, persistenceFailed: false, timestamps: stamps, timeZone: timeZone),
                timestamps: stamps,
                symbolName: MiniBoxTheme.DeliveryTone.failed.symbolName,
                showsTrack: true,
                needsEscalation: false,
                needsPeriodicRefresh: false,
                refreshInterval: 0
            )
        }

        // 3c. Agent explicitly confirmed reading the answer.
        if facts.receiptPhase == .received && facts.declaredByAgent {
            let receivedAt = facts.receiptAt ?? facts.deliveredAt ?? sentAt
            let deliveredAt = facts.deliveredAt ?? receivedAt
            let stamps = TickerDeliveryTimestamps(
                sentAt: sentAt,
                queuedAt: queuedAt,
                wakingAt: facts.wakeRequestedAt,
                deliveredAt: deliveredAt,
                receivedAt: receivedAt
            )
            let detailSuffix = facts.receiptDetail.map { " · \($0)" } ?? ""
            return Evaluation(
                phase: .received,
                tone: .live,
                text: "\(facts.sender) confirmou leitura · \(clock(receivedAt, timeZone: timeZone))\(detailSuffix)",
                steps: buildSteps(phase: .received, persistenceFailed: false, timestamps: stamps, timeZone: timeZone),
                timestamps: stamps,
                symbolName: MiniBoxTheme.DeliveryTone.live.symbolName,
                showsTrack: true,
                needsEscalation: false,
                needsPeriodicRefresh: false,
                refreshInterval: 0
            )
        }

        // 3d. Transport proved delivery; waiting for explicit agent receipt.
        if let deliveredAt = facts.deliveredAt {
            let stamps = TickerDeliveryTimestamps(
                sentAt: sentAt,
                queuedAt: queuedAt,
                wakingAt: facts.wakeRequestedAt,
                deliveredAt: deliveredAt
            )
            let viaSuffix = formattedVia(facts.deliveredVia).map { " · via \($0)" } ?? ""
            return Evaluation(
                phase: .delivered,
                tone: .live,
                text: "Entregue a \(facts.sender) · \(clock(deliveredAt, timeZone: timeZone))\(viaSuffix)",
                steps: buildSteps(phase: .delivered, persistenceFailed: false, timestamps: stamps, timeZone: timeZone),
                timestamps: stamps,
                symbolName: MiniBoxTheme.DeliveryTone.live.symbolName,
                showsTrack: true,
                needsEscalation: false,
                needsPeriodicRefresh: false,
                refreshInterval: 0
            )
        }

        // 3e. Stored safely, not yet delivered to the agent.
        // Manual post-deadline wake shows `waking` briefly so the user gets immediate feedback after clicking.
        let isPostDeadlineManualWake: Bool
        if let wakeAt = facts.wakeRequestedAt,
           elapsed >= deadline,
           wakeAt >= sentAt.addingTimeInterval(deadline),
           now.timeIntervalSince(wakeAt) < manualWakeWindow {
            isPostDeadlineManualWake = true
        } else {
            isPostDeadlineManualWake = false
        }

        if let wakeAt = facts.wakeRequestedAt, elapsed < deadline || isPostDeadlineManualWake {
            let stamps = TickerDeliveryTimestamps(
                sentAt: sentAt,
                queuedAt: wakeAt,
                wakingAt: wakeAt
            )
            let wakeElapsed = max(0, Int(now.timeIntervalSince(wakeAt)))
            let text = wakeElapsed < 1
                ? "Chamando a IA no T3"
                : "Chamando a IA no T3 · \(relativeAgo(since: wakeAt, now: now))"
            return Evaluation(
                phase: .waking,
                tone: .queued,
                text: text,
                steps: buildSteps(phase: .waking, persistenceFailed: false, timestamps: stamps, timeZone: timeZone),
                timestamps: stamps,
                symbolName: "paperplane.circle.fill",
                showsTrack: true,
                needsEscalation: false,
                needsPeriodicRefresh: true,
                refreshInterval: 1,
                transportNote: facts.deliveryError
            )
        }

        // 3f. Past escalation deadline without delivery: unclaimed (attention tone + recovery actions).
        if elapsed >= deadline {
            let stamps = TickerDeliveryTimestamps(
                sentAt: sentAt,
                queuedAt: sentAt,
                wakingAt: facts.wakeRequestedAt
            )
            return Evaluation(
                phase: .unclaimed,
                tone: .attention,
                text: "Ninguém buscou \(relativeAgo(since: sentAt, now: now)) · sua resposta está guardada",
                steps: buildSteps(phase: .unclaimed, persistenceFailed: false, timestamps: stamps, timeZone: timeZone),
                timestamps: stamps,
                symbolName: MiniBoxTheme.DeliveryTone.attention.symbolName,
                showsTrack: true,
                needsEscalation: true,
                needsPeriodicRefresh: true,
                refreshInterval: 5,
                transportNote: facts.deliveryError
            )
        }

        // 3g. Just stored (< 3 s): immediate confirmation.
        if elapsed < min(sentWindow, deadline) {
            let stamps = TickerDeliveryTimestamps(sentAt: sentAt)
            return Evaluation(
                phase: .sent,
                tone: .info,
                text: "Enviado · \(clock(sentAt, timeZone: timeZone))",
                steps: buildSteps(phase: .sent, persistenceFailed: false, timestamps: stamps, timeZone: timeZone),
                timestamps: stamps,
                symbolName: "paperplane.fill",
                showsTrack: true,
                needsEscalation: false,
                needsPeriodicRefresh: true,
                refreshInterval: 1,
                transportNote: facts.deliveryError
            )
        }

        // 3h. Stored and waiting calmly in the queue (< deadline).
        let stamps = TickerDeliveryTimestamps(sentAt: sentAt, queuedAt: sentAt)
        return Evaluation(
            phase: .queued,
            tone: .queued,
            text: "Na fila · guardada, a IA ainda não leu · \(relativeAgo(since: sentAt, now: now))",
            steps: buildSteps(phase: .queued, persistenceFailed: false, timestamps: stamps, timeZone: timeZone),
            timestamps: stamps,
            symbolName: MiniBoxTheme.DeliveryTone.queued.symbolName,
            showsTrack: true,
            needsEscalation: false,
            needsPeriodicRefresh: true,
            refreshInterval: 1,
            transportNote: facts.deliveryError
        )
    }

    /// Returns true while the displayed state carries a live countdown, relative elapsed time, or pending deadline transition.
    public static func needsPeriodicRefresh(for state: TickerInteractionState?, now: Date = Date()) -> Bool {
        guard let state else { return false }
        let eval = evaluate(TickerDeliveryFacts(state: state, hasLiveListener: false), now: now)
        return eval.needsPeriodicRefresh
    }

    /// Maps raw transport identifiers to short, human-readable pt-BR transport labels.
    public static func formattedVia(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        switch cleaned.lowercased() {
        case "t3", "t3_wake", "t3code":
            return "T3"
        case "inbox", "mcp_inbox", "inbox_wait", "mcp_poll", "rest_poll", "mcp_ask":
            return "inbox"
        case "sse", "stream", "remote_stream":
            return "stream"
        case "webhook", "callback":
            return "webhook"
        default:
            return cleaned
        }
    }

    /// Exact wall-clock timestamp formatted as `HH:mm:ss`.
    public static func clock(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    /// Elapsed duration formatted in plain Brazilian Portuguese (`há 12 s`, `há 2 min`, `há 1 h`).
    public static func relativeAgo(since date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "há \(seconds) s" }
        if seconds < 3600 { return "há \(seconds / 60) min" }
        return "há \(seconds / 3600) h"
    }

    /// Remaining duration until expiry (`em 45 s`, `em 5 min`, `em 2 h`).
    public static func remaining(until date: Date, now: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(now)))
        if seconds < 60 { return "em \(seconds) s" }
        if seconds < 3600 { return "em \(seconds / 60) min" }
        return "em \(seconds / 3600) h"
    }

    // MARK: - 5-Step Track Builder

    private static func buildSteps(
        phase: TickerDeliveryPhase,
        persistenceFailed: Bool,
        timestamps: TickerDeliveryTimestamps,
        timeZone: TimeZone
    ) -> [TickerDeliveryStep] {
        let currentIndex: Int
        switch phase {
        case .sent:
            currentIndex = 0
        case .queued, .waking, .unclaimed:
            currentIndex = 1
        case .delivered:
            currentIndex = 2
        case .received:
            currentIndex = 3
        case .completed:
            currentIndex = 4
        case .failed:
            currentIndex = persistenceFailed ? 0 : 4
        case .pending, .expired, .cancelled:
            return []
        }

        let specs: [(kind: TickerDeliveryStep.Kind, label: String, date: Date?)] = [
            (.sent, "Enviado", persistenceFailed ? nil : timestamps.sentAt),
            (.queued, "Na fila", timestamps.queuedAt),
            (.delivered, "Entregue", timestamps.deliveredAt),
            (.received, "Recebido", timestamps.receivedAt),
            (.finished, phase == .failed ? "Falhou" : "Feito", phase == .failed ? timestamps.failedAt : timestamps.completedAt),
        ]

        return specs.enumerated().map { index, spec in
            let stepState: TickerDeliveryStep.State
            if index == currentIndex {
                stepState = .current
            } else if index < currentIndex {
                stepState = .reached
            } else {
                stepState = .upcoming
            }
            let effectiveDate = stepState == .upcoming ? nil : spec.date
            return TickerDeliveryStep(
                id: spec.kind,
                label: spec.label,
                state: stepState,
                timestamp: effectiveDate,
                formattedTime: effectiveDate.map { clock($0, timeZone: timeZone) }
            )
        }
    }
}

/// Formats a complete, self-contained clipboard block for "Copiar com contexto" at `unclaimed`.
public enum TickerDeliveryContextClipboard {
    public static func text(
        for item: TickerItem,
        state: TickerInteractionState,
        response: TickerUserResponse
    ) -> String {
        var lines: [String] = ["[MiniBox 2-Way Reply]"]

        let headline = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !headline.isEmpty {
            lines.append("Headline: \(headline)")
        }

        if let question = questionText(for: item, state: state, headline: headline) {
            lines.append("Pergunta: \(question)")
        }

        lines.append("Resposta: \(answerSummary(response))")
        lines.append(
            "interaction_id=\(state.interactionID) response_id=\(response.id.uuidString) action=\(response.actionID) note=\(response.inputText ?? "")"
        )

        let fields = response.toDictionary().filter {
            ["form_values", "selected_choices", "checked_ids", "selected_variant_id", "visual_pins", "decision_answers"].contains($0.key)
        }
        if !response.formValues.isEmpty || !response.selectedChoices.isEmpty || !response.checkedIDs.isEmpty ||
            response.selectedVariantID != nil || !response.visualPins.isEmpty || !response.decisionAnswers.isEmpty,
           let data = try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys) {
            lines.append(String(decoding: data, as: UTF8.self))
        }

        return lines.joined(separator: "\n")
    }

    private static func questionText(for item: TickerItem, state: TickerInteractionState, headline: String) -> String? {
        if let details = item.details?.trimmingCharacters(in: .whitespacesAndNewlines), !details.isEmpty {
            return details
        }
        if let agentPrompt = state.threadMessages.last(where: { $0.role == .agent })?.text
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !agentPrompt.isEmpty {
            return agentPrompt
        }
        if let placeholder = state.input?.placeholder.trimmingCharacters(in: .whitespacesAndNewlines),
           !placeholder.isEmpty,
           placeholder != "Add a note or response…" {
            return placeholder
        }
        return headline.isEmpty ? nil : headline
    }

    private static func answerSummary(_ response: TickerUserResponse) -> String {
        var parts: [String] = []
        let label = response.actionLabel.isEmpty ? response.actionID : response.actionLabel
        if !label.isEmpty { parts.append(label) }
        if let variant = response.selectedVariantID, !variant.isEmpty {
            parts.append("variante \(variant)")
        }
        if !response.decisionAnswers.isEmpty {
            let decisions = response.decisionAnswers.sorted { $0.key < $1.key }.map { key, answer in
                let note = answer.note.map { " (\($0))" } ?? ""
                return "\(key)=\(answer.choice.rawValue)\(note)"
            }.joined(separator: ", ")
            parts.append(decisions)
        }
        if !response.selectedChoices.isEmpty {
            let choices = response.selectedChoices.sorted { $0.key < $1.key }.flatMap(\.value).joined(separator: ", ")
            if !choices.isEmpty { parts.append(choices) }
        }
        if !response.checkedIDs.isEmpty {
            let checked = response.checkedIDs.sorted { $0.key < $1.key }.flatMap(\.value).joined(separator: ", ")
            if !checked.isEmpty { parts.append(checked) }
        }
        if !response.formValues.isEmpty {
            let values = response.formValues.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
            if !values.isEmpty { parts.append(values) }
        }
        if !response.visualPins.isEmpty {
            let pins = response.visualPins.map { "#\($0.number) \($0.comment)" }.joined(separator: "; ")
            if !pins.isEmpty { parts.append(pins) }
        }
        if let note = response.inputText, !note.isEmpty {
            parts.append("“\(note)”")
        }
        return parts.joined(separator: " · ")
    }
}
