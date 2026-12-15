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
    public var wakeResult: String?
    public var wakeAttempts: Int
    public var nextRecoveryAt: Date?
    public var redeliveryCount: Int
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
        wakeResult: String? = nil,
        wakeAttempts: Int = 0,
        nextRecoveryAt: Date? = nil,
        redeliveryCount: Int = 0,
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
        let trimmedWakeResult = wakeResult?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.wakeResult = (trimmedWakeResult?.isEmpty == false) ? trimmedWakeResult : nil
        self.wakeAttempts = max(0, wakeAttempts)
        self.nextRecoveryAt = nextRecoveryAt
        self.redeliveryCount = max(0, redeliveryCount)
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
            wakeResult: state.wakeResult,
            wakeAttempts: state.wakeAttempts,
            nextRecoveryAt: state.nextRecoveryAt,
            redeliveryCount: state.redeliveryCount,
            hasLiveListener: hasLiveListener,
            persistenceError: persistenceError,
            deliveryError: state.deliveryError
        )
    }
}

/// Active session candidate offered in "Enviar a outra sessão ativa".
public struct TickerRerouteSession: Identifiable, Equatable, Sendable {
    public let principalID: String
    public let lastSeen: Date
    public var id: String { principalID }

    public init(principalID: String, lastSeen: Date) {
        self.principalID = principalID
        self.lastSeen = lastSeen
    }

    /// Plain display name for a session principal (`local:codex-2` → `codex-2`).
    public var displayName: String {
        if principalID.hasPrefix("local:") {
            let stripped = String(principalID.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            return stripped.isEmpty ? principalID : stripped
        }
        return principalID
    }
}

/// Honest UI result of attempting to reroute an answer to another live session.
public struct TickerRerouteFeedback: Equatable, Sendable {
    public let succeeded: Bool
    public let message: String

    public init(succeeded: Bool, message: String) {
        self.succeeded = succeeded
        self.message = message
    }

    public static func evaluate(succeeded: Bool, targetPrincipalID: String) -> Self {
        let label = TickerRerouteSession(principalID: targetPrincipalID, lastSeen: .distantPast).displayName
        if succeeded {
            return Self(succeeded: true, message: "Reenviado para \(label)")
        }
        return Self(succeeded: false, message: "Não consegui reenviar")
    }
}

/// Exact timestamps recorded for each reached milestone of a delivery lifecycle.
/// Unknown timestamps remain `nil` and render as `"—"`; never reconstructed from later receipts.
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

/// One step on the delivery track: Enviado → Na fila → [Chamando] → Entregue → Recebido → Feito/Falhou.
public struct TickerDeliveryStep: Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Equatable, Hashable, Sendable {
        case sent
        case queued
        case waking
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

/// Generation-5.1 single honest delivery phase evaluator shared by bar, Radar, Theater, composer and AI layer
/// (docs/specs/2026-12-14-veto-2way-protocol-v5.md §4.1 and §4.8).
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

    /// Placeholder rendered whenever a reached or current milestone has no recorded timestamp.
    public static let unknownTimePlaceholder = "—"

    /// Complete evaluated view-model returned by `TickerDeliveryPhase.evaluate`.
    public struct Evaluation: Equatable, Sendable {
        public let phase: TickerDeliveryPhase
        public let tone: MiniBoxTheme.DeliveryTone
        public let text: String
        /// Concise status label derived from the exact same evaluation (for bar, rows, filters and AI layer).
        public let shortLabel: String
        public let steps: [TickerDeliveryStep]
        public let timestamps: TickerDeliveryTimestamps
        public let symbolName: String
        public let showsTrack: Bool
        public let needsEscalation: Bool
        public let needsPeriodicRefresh: Bool
        public let refreshInterval: TimeInterval
        public let transportNote: String?
        public let nextRecoveryAt: Date?

        public init(
            phase: TickerDeliveryPhase,
            tone: MiniBoxTheme.DeliveryTone,
            text: String,
            shortLabel: String = "",
            steps: [TickerDeliveryStep],
            timestamps: TickerDeliveryTimestamps,
            symbolName: String,
            showsTrack: Bool,
            needsEscalation: Bool,
            needsPeriodicRefresh: Bool,
            refreshInterval: TimeInterval,
            transportNote: String? = nil,
            nextRecoveryAt: Date? = nil
        ) {
            self.phase = phase
            self.tone = tone
            self.text = text
            self.shortLabel = shortLabel.isEmpty ? text : shortLabel
            self.steps = steps
            self.timestamps = timestamps
            self.symbolName = symbolName
            self.showsTrack = showsTrack
            self.needsEscalation = needsEscalation
            self.needsPeriodicRefresh = needsPeriodicRefresh
            self.refreshInterval = refreshInterval
            self.transportNote = transportNote
            self.nextRecoveryAt = nextRecoveryAt
        }
    }

    /// Seconds immediately after persisting an answer during which it reads "Enviado · HH:mm:ss".
    public static let sentWindow: TimeInterval = 3
    /// Seconds after a post-deadline manual wake during which it shows active wake feedback before re-escalating.
    public static let manualWakeWindow: TimeInterval = 15

    /// Convenience entrypoint for evaluating a `TickerInteractionState` directly.
    public static func evaluate(
        state: TickerInteractionState,
        sender: String? = nil,
        hasLiveListener: Bool = false,
        now: Date = Date(),
        escalateAfter: TimeInterval = 60,
        timeZone: TimeZone = .current
    ) -> Evaluation {
        evaluate(
            TickerDeliveryFacts(state: state, hasLiveListener: hasLiveListener, sender: sender),
            now: now,
            escalateAfter: escalateAfter,
            timeZone: timeZone
        )
    }

    /// Filters broker live sessions into reroute candidates, excluding blank IDs and the card's own owner.
    public static func rerouteTargets(
        from sessions: [(principalID: String, lastSeen: Date)],
        excludingOwner ownerPrincipalID: String? = nil
    ) -> [TickerRerouteSession] {
        let excluded = ownerPrincipalID?.trimmingCharacters(in: .whitespacesAndNewlines)
        return sessions.compactMap { entry in
            let cleaned = entry.principalID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return nil }
            if let excluded, !excluded.isEmpty, cleaned == excluded { return nil }
            return TickerRerouteSession(principalID: cleaned, lastSeen: entry.lastSeen)
        }
    }

    /// Pure derivation of the delivery phase, pt-BR sentence, concise shortLabel, exact step timestamps, and contrast-verified tone.
    /// - "Não entregue" is emitted ONLY when `facts.persistenceError` is present (answer failed to persist).
    /// - `delivered` (handed off to a listener without agent receipt) is ALWAYS calm `.queued`, NEVER green `.live`,
    ///   and still escalates after `escalateAfter` seconds (default 60 s).
    /// - Only `receiptPhase == .received && declaredByAgent` turns green (`.live`).
    /// - Unknown timestamps remain `nil` and render as `"—"`; never reconstructed from later receipts or `now`.
    public static func evaluate(
        _ facts: TickerDeliveryFacts,
        now: Date = Date(),
        escalateAfter: TimeInterval = 60,
        timeZone: TimeZone = .current
    ) -> Evaluation {
        // 1. Persistence failure: the only case where the answer was not safely stored.
        if let persistErr = facts.persistenceError {
            let stamps = TickerDeliveryTimestamps()
            let steps = buildSteps(
                phase: .failed,
                persistenceFailed: true,
                wakeResult: nil,
                hasWakeStep: false,
                timestamps: stamps,
                timeZone: timeZone
            )
            return Evaluation(
                phase: .failed,
                tone: .failed,
                text: "Não entregue · \(persistErr)",
                shortLabel: "Falhou",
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
                        shortLabel: "Expirada",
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
                        shortLabel: "Sua decisão",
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
                    shortLabel: "Sua decisão",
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
                    shortLabel: "Expirada",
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
                    shortLabel: "Encerrada",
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
        // Never invent timestamps when unknown.
        let sentAt = facts.respondedAt
        let queuedAt = sentAt
        let normalizedWakeResult = facts.wakeResult?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hasWakeStep = facts.wakeRequestedAt != nil || (normalizedWakeResult?.isEmpty == false) || facts.wakeAttempts > 0

        // 3a. Agent reported completion.
        if facts.receiptPhase == .completed {
            let stamps = TickerDeliveryTimestamps(
                sentAt: sentAt,
                queuedAt: queuedAt,
                wakingAt: facts.wakeRequestedAt,
                deliveredAt: facts.deliveredAt,
                receivedAt: nil,
                completedAt: facts.receiptAt
            )
            let text: String
            if let detail = facts.receiptDetail {
                text = "Feito · \(detail)"
            } else if facts.asksForContext {
                text = "Feito · \(facts.sender) respondeu"
            } else if let doneAt = facts.receiptAt {
                text = "Feito · \(clock(doneAt, timeZone: timeZone))"
            } else {
                text = "Feito · \(unknownTimePlaceholder)"
            }
            return Evaluation(
                phase: .completed,
                tone: .done,
                text: text,
                shortLabel: "Feito",
                steps: buildSteps(
                    phase: .completed,
                    persistenceFailed: false,
                    wakeResult: normalizedWakeResult,
                    hasWakeStep: hasWakeStep,
                    timestamps: stamps,
                    timeZone: timeZone
                ),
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
            let stamps = TickerDeliveryTimestamps(
                sentAt: sentAt,
                queuedAt: queuedAt,
                wakingAt: facts.wakeRequestedAt,
                deliveredAt: facts.deliveredAt,
                receivedAt: nil,
                failedAt: facts.receiptAt
            )
            let text: String
            if let detail = facts.receiptDetail {
                text = "Falhou · \(detail)"
            } else if let failedAt = facts.receiptAt {
                text = "Falhou · \(clock(failedAt, timeZone: timeZone))"
            } else {
                text = "Falhou · \(unknownTimePlaceholder)"
            }
            return Evaluation(
                phase: .failed,
                tone: .failed,
                text: text,
                shortLabel: "Falhou",
                steps: buildSteps(
                    phase: .failed,
                    persistenceFailed: false,
                    wakeResult: normalizedWakeResult,
                    hasWakeStep: hasWakeStep,
                    timestamps: stamps,
                    timeZone: timeZone
                ),
                timestamps: stamps,
                symbolName: MiniBoxTheme.DeliveryTone.failed.symbolName,
                showsTrack: true,
                needsEscalation: false,
                needsPeriodicRefresh: false,
                refreshInterval: 0
            )
        }

        // 3c. Agent explicitly confirmed reading the answer (ONLY case where an answer turns green).
        if facts.receiptPhase == .received && facts.declaredByAgent {
            let stamps = TickerDeliveryTimestamps(
                sentAt: sentAt,
                queuedAt: queuedAt,
                wakingAt: facts.wakeRequestedAt,
                deliveredAt: facts.deliveredAt,
                receivedAt: facts.receiptAt
            )
            let timeText = facts.receiptAt.map { clock($0, timeZone: timeZone) } ?? unknownTimePlaceholder
            let detailSuffix = facts.receiptDetail.map { " · \($0)" } ?? ""
            return Evaluation(
                phase: .received,
                tone: .live,
                text: "\(facts.sender) confirmou leitura · \(timeText)\(detailSuffix)",
                shortLabel: "Recebido",
                steps: buildSteps(
                    phase: .received,
                    persistenceFailed: false,
                    wakeResult: normalizedWakeResult,
                    hasWakeStep: hasWakeStep,
                    timestamps: stamps,
                    timeZone: timeZone
                ),
                timestamps: stamps,
                symbolName: MiniBoxTheme.DeliveryTone.live.symbolName,
                showsTrack: true,
                needsEscalation: false,
                needsPeriodicRefresh: false,
                refreshInterval: 0
            )
        }

        // Below this line, no declaredByAgent receipt exists yet.
        // Recovery, redelivery, and 60 s escalation continue even after listener hand-off.
        let deadline = max(0, escalateAfter)
        let elapsedAnchor = sentAt ?? facts.deliveredAt
        let elapsed: TimeInterval? = elapsedAnchor.map { max(0, now.timeIntervalSince($0)) }
        let isOverdue = elapsed.map { $0 >= deadline } ?? false

        let upcomingRecovery: Date? = {
            guard let next = facts.nextRecoveryAt, next >= now else { return nil }
            return next
        }()
        let recoverySuffix = upcomingRecovery.map { " · nova tentativa às \(clock($0, timeZone: timeZone))" } ?? ""
        let redeliverySuffix: String = {
            guard facts.redeliveryCount > 0 else { return "" }
            return facts.redeliveryCount == 1 ? " · 1 reenvio" : " · \(facts.redeliveryCount) reenvios"
        }()

        // Post-deadline manual wake only shows active wake feedback when wakeResult is "started" or "queued".
        let isPostDeadlineActiveWake: Bool
        if let wakeAt = facts.wakeRequestedAt,
           let anchor = elapsedAnchor,
           isOverdue,
           normalizedWakeResult == "started" || normalizedWakeResult == "queued",
           wakeAt >= anchor.addingTimeInterval(deadline),
           now.timeIntervalSince(wakeAt) < manualWakeWindow {
            isPostDeadlineActiveWake = true
        } else {
            isPostDeadlineActiveWake = false
        }

        // 3d. Past escalation deadline without agent receipt (INCLUDING after hand-off to a listener).
        if isOverdue && !isPostDeadlineActiveWake {
            let stamps = TickerDeliveryTimestamps(
                sentAt: sentAt,
                queuedAt: queuedAt,
                wakingAt: facts.wakeRequestedAt,
                deliveredAt: facts.deliveredAt
            )
            let text: String
            let shortLabel: String
            if let deliveredAt = facts.deliveredAt {
                let viaSuffix = formattedVia(facts.deliveredVia).map { " · via \($0)" } ?? ""
                let pendingAge = relativeAgo(since: deliveredAt, now: now)
                let wakeNote = overdueWakeSuffix(for: normalizedWakeResult)
                text = "Entregue ao ouvinte · leitura não confirmada \(pendingAge)\(viaSuffix)\(redeliverySuffix)\(wakeNote)\(recoverySuffix)"
                shortLabel = "Entregue ao ouvinte · sem confirmação"
            } else {
                let agePart = sentAt.map { " \(relativeAgo(since: $0, now: now))" } ?? ""
                let wakeNote = overdueWakeSuffix(for: normalizedWakeResult)
                text = "Ninguém buscou\(agePart)\(wakeNote) · sua resposta está guardada\(recoverySuffix)"
                shortLabel = "Ninguém buscou"
            }
            return Evaluation(
                phase: .unclaimed,
                tone: .attention,
                text: text,
                shortLabel: shortLabel,
                steps: buildSteps(
                    phase: .unclaimed,
                    persistenceFailed: false,
                    wakeResult: normalizedWakeResult,
                    hasWakeStep: hasWakeStep,
                    timestamps: stamps,
                    timeZone: timeZone
                ),
                timestamps: stamps,
                symbolName: MiniBoxTheme.DeliveryTone.attention.symbolName,
                showsTrack: true,
                needsEscalation: true,
                needsPeriodicRefresh: true,
                refreshInterval: upcomingRecovery != nil ? 1 : 5,
                transportNote: facts.deliveryError,
                nextRecoveryAt: upcomingRecovery
            )
        }

        // 3e. Handed off to a listener/transport, receipt still pending (< escalation deadline).
        // Calm queued tone — NEVER green.
        if let deliveredAt = facts.deliveredAt {
            let stamps = TickerDeliveryTimestamps(
                sentAt: sentAt,
                queuedAt: queuedAt,
                wakingAt: facts.wakeRequestedAt,
                deliveredAt: deliveredAt
            )
            let pendingAge = relativeAgo(since: deliveredAt, now: now)
            let viaSuffix = formattedVia(facts.deliveredVia).map { " · via \($0)" } ?? ""
            let text = "Entregue ao ouvinte · leitura pendente \(pendingAge)\(viaSuffix)\(redeliverySuffix)\(recoverySuffix)"
            return Evaluation(
                phase: .delivered,
                tone: .queued,
                text: text,
                shortLabel: "Entregue ao ouvinte · leitura pendente",
                steps: buildSteps(
                    phase: .delivered,
                    persistenceFailed: false,
                    wakeResult: normalizedWakeResult,
                    hasWakeStep: hasWakeStep,
                    timestamps: stamps,
                    timeZone: timeZone
                ),
                timestamps: stamps,
                symbolName: "tray.and.arrow.down.fill",
                showsTrack: true,
                needsEscalation: false,
                needsPeriodicRefresh: true,
                refreshInterval: 1,
                transportNote: facts.deliveryError,
                nextRecoveryAt: upcomingRecovery
            )
        }

        // 3f. Wake result explicitly recorded (only "started" reads "Chamando no T3").
        if let wakeResult = normalizedWakeResult, !wakeResult.isEmpty {
            let stamps = TickerDeliveryTimestamps(
                sentAt: sentAt,
                queuedAt: queuedAt,
                wakingAt: facts.wakeRequestedAt
            )
            let wakeAgeSuffix: String = {
                guard let wakeAt = facts.wakeRequestedAt, Int(now.timeIntervalSince(wakeAt)) >= 1 else { return "" }
                return " · \(relativeAgo(since: wakeAt, now: now))"
            }()
            let attemptSuffix = facts.wakeAttempts > 1 ? " · tentativa \(facts.wakeAttempts)" : ""

            switch wakeResult {
            case "started":
                let text = "Chamando no T3\(wakeAgeSuffix)\(attemptSuffix)\(recoverySuffix)"
                return Evaluation(
                    phase: .waking,
                    tone: .queued,
                    text: text,
                    shortLabel: "Chamando no T3",
                    steps: buildSteps(
                        phase: .waking,
                        persistenceFailed: false,
                        wakeResult: wakeResult,
                        hasWakeStep: true,
                        timestamps: stamps,
                        timeZone: timeZone
                    ),
                    timestamps: stamps,
                    symbolName: "paperplane.circle.fill",
                    showsTrack: true,
                    needsEscalation: false,
                    needsPeriodicRefresh: true,
                    refreshInterval: 1,
                    transportNote: facts.deliveryError,
                    nextRecoveryAt: upcomingRecovery
                )

            case "queued":
                let text = "IA ocupada · aviso na fila do T3\(wakeAgeSuffix)\(attemptSuffix)\(recoverySuffix)"
                return Evaluation(
                    phase: .waking,
                    tone: .queued,
                    text: text,
                    shortLabel: "IA ocupada · aviso na fila do T3",
                    steps: buildSteps(
                        phase: .waking,
                        persistenceFailed: false,
                        wakeResult: wakeResult,
                        hasWakeStep: true,
                        timestamps: stamps,
                        timeZone: timeZone
                    ),
                    timestamps: stamps,
                    symbolName: MiniBoxTheme.DeliveryTone.queued.symbolName,
                    showsTrack: true,
                    needsEscalation: false,
                    needsPeriodicRefresh: true,
                    refreshInterval: 1,
                    transportNote: facts.deliveryError,
                    nextRecoveryAt: upcomingRecovery
                )

            case "refused_pending_request":
                let text = "Aviso recusado no T3 · há pedido pendente na conversa · resposta guardada\(recoverySuffix)"
                return Evaluation(
                    phase: .waking,
                    tone: .attention,
                    text: text,
                    shortLabel: "Aviso recusado no T3",
                    steps: buildSteps(
                        phase: .waking,
                        persistenceFailed: false,
                        wakeResult: wakeResult,
                        hasWakeStep: true,
                        timestamps: stamps,
                        timeZone: timeZone
                    ),
                    timestamps: stamps,
                    symbolName: MiniBoxTheme.DeliveryTone.attention.symbolName,
                    showsTrack: true,
                    needsEscalation: true,
                    needsPeriodicRefresh: true,
                    refreshInterval: upcomingRecovery != nil ? 1 : 5,
                    transportNote: facts.deliveryError,
                    nextRecoveryAt: upcomingRecovery
                )

            default:
                // "failed" or any unrecognized wake result reads plainly as failed in attention tone.
                let text = "Falha ao chamar no T3 · resposta guardada\(recoverySuffix)"
                return Evaluation(
                    phase: .waking,
                    tone: .attention,
                    text: text,
                    shortLabel: "Falha ao chamar no T3",
                    steps: buildSteps(
                        phase: .waking,
                        persistenceFailed: false,
                        wakeResult: wakeResult,
                        hasWakeStep: true,
                        timestamps: stamps,
                        timeZone: timeZone
                    ),
                    timestamps: stamps,
                    symbolName: MiniBoxTheme.DeliveryTone.attention.symbolName,
                    showsTrack: true,
                    needsEscalation: true,
                    needsPeriodicRefresh: true,
                    refreshInterval: upcomingRecovery != nil ? 1 : 5,
                    transportNote: facts.deliveryError,
                    nextRecoveryAt: upcomingRecovery
                )
            }
        }

        // 3g. Just stored (< 3 s): immediate confirmation when respondedAt is known.
        if let sentAt, let elapsed, elapsed < min(sentWindow, deadline) {
            let stamps = TickerDeliveryTimestamps(sentAt: sentAt, wakingAt: facts.wakeRequestedAt)
            return Evaluation(
                phase: .sent,
                tone: .info,
                text: "Enviado · \(clock(sentAt, timeZone: timeZone))\(recoverySuffix)",
                shortLabel: "Enviado",
                steps: buildSteps(
                    phase: .sent,
                    persistenceFailed: false,
                    wakeResult: nil,
                    hasWakeStep: hasWakeStep,
                    timestamps: stamps,
                    timeZone: timeZone
                ),
                timestamps: stamps,
                symbolName: "paperplane.fill",
                showsTrack: true,
                needsEscalation: false,
                needsPeriodicRefresh: true,
                refreshInterval: 1,
                transportNote: facts.deliveryError,
                nextRecoveryAt: upcomingRecovery
            )
        }

        // 3h. Stored and waiting calmly in the queue (< deadline).
        // Honest wording: "leitura ainda não confirmada" (never "a IA ainda não leu").
        let stamps = TickerDeliveryTimestamps(
            sentAt: sentAt,
            queuedAt: queuedAt,
            wakingAt: facts.wakeRequestedAt
        )
        let ageSuffix = sentAt.map { " · \(relativeAgo(since: $0, now: now))" } ?? ""
        return Evaluation(
            phase: .queued,
            tone: .queued,
            text: "Na fila · guardada, leitura ainda não confirmada\(ageSuffix)\(recoverySuffix)",
            shortLabel: "Na fila · leitura pendente",
            steps: buildSteps(
                phase: .queued,
                persistenceFailed: false,
                wakeResult: nil,
                hasWakeStep: hasWakeStep,
                timestamps: stamps,
                timeZone: timeZone
            ),
            timestamps: stamps,
            symbolName: MiniBoxTheme.DeliveryTone.queued.symbolName,
            showsTrack: true,
            needsEscalation: false,
            needsPeriodicRefresh: sentAt != nil || upcomingRecovery != nil,
            refreshInterval: 1,
            transportNote: facts.deliveryError,
            nextRecoveryAt: upcomingRecovery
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

    // MARK: - Helpers

    private static func overdueWakeSuffix(for normalizedWakeResult: String?) -> String {
        switch normalizedWakeResult {
        case "refused_pending_request":
            return " · aviso recusado no T3 (pedido pendente)"
        case "failed":
            return " · falha ao chamar no T3"
        case "queued":
            return " · IA ocupada (aviso na fila do T3)"
        default:
            return ""
        }
    }

    private static func wakingStepLabel(for normalizedWakeResult: String?) -> String {
        switch normalizedWakeResult {
        case "started":
            return "Chamando"
        case "queued":
            return "Fila T3"
        case "refused_pending_request":
            return "Recusado"
        case "failed":
            return "Falha T3"
        default:
            return "T3"
        }
    }

    // MARK: - Step Track Builder

    private static func buildSteps(
        phase: TickerDeliveryPhase,
        persistenceFailed: Bool,
        wakeResult: String?,
        hasWakeStep: Bool,
        timestamps: TickerDeliveryTimestamps,
        timeZone: TimeZone
    ) -> [TickerDeliveryStep] {
        let currentKind: TickerDeliveryStep.Kind
        switch phase {
        case .sent:
            currentKind = .sent
        case .queued:
            currentKind = .queued
        case .waking:
            currentKind = hasWakeStep ? .waking : .queued
        case .unclaimed:
            if timestamps.deliveredAt != nil {
                currentKind = .delivered
            } else if hasWakeStep {
                currentKind = .waking
            } else {
                currentKind = .queued
            }
        case .delivered:
            currentKind = .delivered
        case .received:
            currentKind = .received
        case .completed:
            currentKind = .finished
        case .failed:
            currentKind = persistenceFailed ? .sent : .finished
        case .pending, .expired, .cancelled:
            return []
        }

        var specs: [(kind: TickerDeliveryStep.Kind, label: String, date: Date?)] = [
            (.sent, "Enviado", persistenceFailed ? nil : timestamps.sentAt),
            (.queued, "Na fila", timestamps.queuedAt),
        ]
        if hasWakeStep {
            specs.append((.waking, wakingStepLabel(for: wakeResult), timestamps.wakingAt))
        }
        specs.append(contentsOf: [
            (.delivered, "Entregue", timestamps.deliveredAt),
            (.received, "Recebido", timestamps.receivedAt),
            (.finished, phase == .failed ? "Falhou" : "Feito", phase == .failed ? timestamps.failedAt : timestamps.completedAt),
        ])

        let currentIndex = specs.firstIndex(where: { $0.kind == currentKind }) ?? 0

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
            let formattedTime: String? = stepState == .upcoming
                ? nil
                : (effectiveDate.map { clock($0, timeZone: timeZone) } ?? unknownTimePlaceholder)
            return TickerDeliveryStep(
                id: spec.kind,
                label: spec.label,
                state: stepState,
                timestamp: effectiveDate,
                formattedTime: formattedTime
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
