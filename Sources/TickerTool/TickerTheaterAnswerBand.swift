import MiniBoxCore
import SwiftUI

/// What happened after the user answered in the Theater, derived directly from `TickerDeliveryPhase`.
/// Never duplicates status wording, never turns green on listener hand-off, and never invents timestamps.
struct TickerTheaterAnswerState: Equatable {
    let evaluation: TickerDeliveryPhase.Evaluation
    let facts: TickerDeliveryFacts
    let timeZone: TimeZone
    let escalateAfter: TimeInterval
    /// What the user sent, in words: "Sua resposta: Escolher · variante A".
    let answer: String
    /// The agent's newest message after the answer.
    let reply: TickerThreadMessage?

    var phase: TickerDeliveryPhase { evaluation.phase }
    var tone: MiniBoxTheme.DeliveryTone { evaluation.tone }
    /// Exact delivery sentence from `TickerDeliveryPhase.evaluate`.
    var title: String { evaluation.text }
    /// Concise status label from `TickerDeliveryPhase.evaluate`.
    var shortLabel: String { evaluation.shortLabel }

    static func evaluate(
        _ state: TickerInteractionState?,
        sender: String,
        hasLiveListener: Bool = false,
        now: Date = Date(),
        escalateAfter: TimeInterval = 60,
        timeZone: TimeZone = .current
    ) -> Self? {
        guard let state, state.effectiveStatus == .responded, let response = state.response else { return nil }
        var said = [response.actionLabel]
        if let variant = response.selectedVariantID, !variant.isEmpty { said.append("variante " + variant.uppercased()) }
        if !response.decisionAnswers.isEmpty {
            said.append(response.decisionAnswers.count == 1 ? "1 decisão" : "\(response.decisionAnswers.count) decisões")
        }
        if let note = response.inputText?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            said.append("“" + (note.count > 80 ? String(note.prefix(79)) + "…" : note) + "”")
        }
        let answer = "Sua resposta: " + said.filter { !$0.isEmpty }.joined(separator: " · ")
        let reply = state.threadMessages.last { $0.role == .agent && $0.timestamp >= response.respondedAt }
        let facts = TickerDeliveryFacts(state: state, hasLiveListener: hasLiveListener, sender: sender)
        let evaluation = TickerDeliveryPhase.evaluate(
            facts,
            now: now,
            escalateAfter: escalateAfter,
            timeZone: timeZone
        )
        return Self(
            evaluation: evaluation,
            facts: facts,
            timeZone: timeZone,
            escalateAfter: escalateAfter,
            answer: answer,
            reply: reply
        )
    }

    func evaluated(at now: Date) -> TickerDeliveryPhase.Evaluation {
        TickerDeliveryPhase.evaluate(
            facts,
            now: now,
            escalateAfter: escalateAfter,
            timeZone: timeZone
        )
    }
}

/// When the Theater shows the conversation rail, and where the reply goes.
enum TickerTheaterConversation {
    /// The user's own choice wins; otherwise the rail opens as soon as there is something to read.
    static func isVisible(userChoice: Bool?, item: TickerItem, hasLocalTalk: Bool) -> Bool {
        if let userChoice { return userChoice }
        let thread = item.interaction?.threadMessages ?? []
        return !thread.isEmpty || item.interaction?.effectiveStatus == .responded || hasLocalTalk
    }

    /// Changes when a line is added anywhere, so the newest stays in sight.
    static func key(_ item: TickerItem, talkSize: Int) -> Int {
        talkSize + (item.interaction?.threadMessages.count ?? 0) * 1_000
    }

    /// A multi-turn card whose agent spoke last: the reply box answers the agent, not the private AI.
    static func repliesToAgent(_ item: TickerItem) -> Bool {
        guard let state = item.interaction, state.multiTurn, item.canReachSender else { return false }
        return state.threadMessages.last?.role == .agent
    }
}

/// The pinned band under the stage once the user answered, backed by the single `TickerDeliveryPhase` evaluator.
struct TickerTheaterAnswerBand: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: TickerTheaterAnswerState
    let sender: String
    let palette: TickerHUDPalette
    /// One line while the conversation is on screen: it already shows the answer and the agent's reply.
    var compact = false
    var onOpenConversation: (() -> Void)?

    var body: some View {
        if state.evaluation.needsPeriodicRefresh {
            TimelineView(.periodic(from: .now, by: max(1, state.evaluation.refreshInterval))) { context in
                bandContent(evaluation: state.evaluated(at: context.date))
            }
        } else {
            bandContent(evaluation: state.evaluation)
        }
    }

    private func bandContent(evaluation: TickerDeliveryPhase.Evaluation) -> some View {
        let style = MiniBoxTheme.VetoGlass.deliveryToneStyle(for: evaluation.tone)
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
        return VStack(alignment: .leading, spacing: metrics.space(10)) {
            HStack(alignment: .center, spacing: metrics.space(14)) {
                Image(systemName: evaluation.symbolName)
                    .font(.system(size: metrics.icon(17), weight: .semibold))
                    .foregroundStyle(style.badgeInkColor)
                    .frame(width: metrics.space(36), height: metrics.space(36))
                    .background(style.badgeFillColor, in: Circle())
                    .overlay(Circle().strokeBorder(style.borderColor, lineWidth: 1))
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: metrics.space(4)) {
                    HStack(alignment: .center, spacing: metrics.space(8)) {
                        if evaluation.tone == .attention {
                            Text("Atenção")
                                .font(metrics.font(.micro).weight(.bold))
                                .foregroundStyle(style.badgeInkColor)
                                .padding(.horizontal, metrics.space(7))
                                .padding(.vertical, metrics.space(3))
                                .background(style.badgeFillColor, in: Capsule())
                                .fixedSize()
                        }
                        Text(evaluation.text)
                            .font(metrics.font(15, weight: .semibold))
                            .foregroundStyle(evaluation.tone == .info ? palette.primaryText : style.inkColor)
                            .lineLimit(compact ? 1 : nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !compact {
                        Text(state.answer)
                            .font(metrics.font(.caption))
                            .foregroundStyle(palette.tertiaryText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: metrics.space(12))
                stepsRail(evaluation: evaluation, style: style)
                if !compact, let onOpenConversation, state.reply != nil {
                    TickerPill(title: "Ver conversa", isPrimary: true, action: onOpenConversation)
                }
            }
            if !compact, let reply = state.reply {
                HStack(alignment: .firstTextBaseline, spacing: metrics.space(8)) {
                    Text(reply.author)
                        .font(metrics.font(.callout).weight(.semibold))
                        .foregroundStyle(RadarGlass.metric)
                    Text(MiniBoxPlainText.line(reply.text.replacingOccurrences(of: "\n", with: " ")))
                        .font(metrics.font(.callout))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, metrics.space(50))
                .transition(.opacity)
            }
        }
        .padding(.horizontal, metrics.space(18))
        .padding(.vertical, metrics.space(compact ? 8 : 12))
        .background(shape.fill(MiniBoxTheaterGlass.card))
        .overlay(shape.strokeBorder(style.borderColor, lineWidth: 1))
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: evaluation.phase)
        .accessibilityElement(children: .combine)
    }

    private func stepsRail(
        evaluation: TickerDeliveryPhase.Evaluation,
        style: MiniBoxTheme.DeliveryToneStyle
    ) -> some View {
        HStack(spacing: metrics.space(6)) {
            ForEach(Array(evaluation.steps.enumerated()), id: \.element.id) { index, step in
                if index > 0 {
                    Rectangle()
                        .fill(step.isReached ? style.dotColor : palette.divider)
                        .frame(width: metrics.space(12), height: 1.5)
                }
                VStack(spacing: 2) {
                    HStack(spacing: metrics.space(4)) {
                        Circle()
                            .fill(step.isReached ? style.dotColor : palette.divider)
                            .frame(width: metrics.space(7), height: metrics.space(7))
                        Text(step.label)
                            .font(metrics.font(.caption).weight(step.state == .current ? .semibold : .regular))
                            .foregroundStyle(
                                step.state == .current
                                    ? style.inkColor
                                    : (step.isReached ? palette.secondaryText : palette.tertiaryText)
                            )
                    }
                    if let time = step.formattedTime {
                        Text(time)
                            .font(metrics.font(9, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(step.state == .current ? style.inkColor : palette.tertiaryText)
                    }
                }
            }
        }
        .fixedSize()
    }
}
