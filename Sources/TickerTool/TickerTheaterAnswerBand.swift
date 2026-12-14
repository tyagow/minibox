import MiniBoxCore
import SwiftUI

/// What happened after the user answered in the Theater: sent, read by the agent, done or failed.
/// Never a silent close and never the same buttons again.
struct TickerTheaterAnswerState: Equatable {
    enum Phase: Int, Equatable { case sent, delivered, received, done, failed }

    let phase: Phase
    /// "Enviado · 17:11", "Recebido pelo agente · 17:12", "Feito · 17:14".
    let title: String
    let detail: String
    /// What the user sent, in words: "Sua resposta: Escolher · variante A".
    let answer: String
    /// The agent's newest message after the answer.
    let reply: TickerThreadMessage?

    /// 0 sent, 1 read by the agent, 2 finished, for the three-step line.
    var step: Int {
        switch phase {
        case .sent, .delivered: 0
        case .received: 1
        case .done, .failed: 2
        }
    }

    static func evaluate(_ state: TickerInteractionState?, sender: String, timeZone: TimeZone = .current) -> Self? {
        guard let state, state.effectiveStatus == .responded, let response = state.response else { return nil }
        let clock = { (date: Date) -> String in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        }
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
        let receiptDetail = state.agentReceipt?.detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let given = receiptDetail?.isEmpty == false ? receiptDetail : nil

        switch state.agentReceipt?.phase {
        case .completed:
            let at = state.agentReceipt?.updatedAt ?? response.respondedAt
            return .init(phase: .done, title: "Feito · " + clock(at), detail: given ?? "\(sender) concluiu o que você pediu.",
                         answer: answer, reply: reply)
        case .failed:
            let at = state.agentReceipt?.updatedAt ?? response.respondedAt
            return .init(phase: .failed, title: "Falhou · " + clock(at), detail: given ?? "\(sender) não conseguiu concluir.",
                         answer: answer, reply: reply)
        case .received where state.agentReceipt?.declaredByAgent == true:
            let at = state.agentReceipt?.updatedAt ?? response.respondedAt
            return .init(phase: .received, title: "Recebido pelo agente · " + clock(at),
                         detail: given ?? "\(sender) leu sua resposta.", answer: answer, reply: reply)
        default:
            if let reply {
                return .init(phase: .received, title: "\(sender) respondeu · " + clock(reply.timestamp),
                             detail: "A resposta está na conversa.", answer: answer, reply: reply)
            }
            if let delivered = state.deliveredToAgentAt {
                return .init(phase: .delivered, title: "Enviado · " + clock(response.respondedAt),
                             detail: "Entregue a \(sender) às \(clock(delivered)). Esperando a leitura.", answer: answer, reply: nil)
            }
            let error = state.deliveryError.map { " (\($0))" } ?? ""
            return .init(phase: .sent, title: "Enviado · " + clock(response.respondedAt),
                         detail: "Salvo no Radar. \(sender) recebe quando voltar a ouvir" + error + ".", answer: answer, reply: nil)
        }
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

/// The pinned band under the stage once the user answered.
struct TickerTheaterAnswerBand: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: TickerTheaterAnswerState
    let sender: String
    let palette: TickerHUDPalette
    /// One line while the conversation is on screen: it already shows the answer and the agent's reply.
    var compact = false
    var onOpenConversation: (() -> Void)?

    private var tint: Color {
        switch state.phase {
        case .failed: TickerTheme.breaking
        case .sent, .delivered: RadarGlass.amber
        case .received, .done: RadarGlass.metric
        }
    }

    private var symbol: String {
        switch state.phase {
        case .sent, .delivered: "paperplane.fill"
        case .received: "tray.and.arrow.down.fill"
        case .done: "checkmark.seal.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            HStack(alignment: .center, spacing: metrics.space(14)) {
                Image(systemName: symbol)
                    .font(.system(size: metrics.icon(18), weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: metrics.space(36), height: metrics.space(36))
                    .background(tint.opacity(0.14), in: Circle())
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: metrics.space(3)) {
                    Text(state.title)
                        .font(metrics.font(16, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                    Text(state.detail)
                        .font(metrics.font(.callout))
                        .foregroundStyle(state.phase == .failed ? tint : palette.secondaryText)
                        .lineLimit(compact ? 1 : nil)
                        .fixedSize(horizontal: false, vertical: true)
                    if !compact {
                        Text(state.answer)
                            .font(metrics.font(.caption))
                            .foregroundStyle(palette.tertiaryText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: metrics.space(12))
                steps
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
        .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
            .fill(MiniBoxTheaterGlass.card))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
            .strokeBorder(tint.opacity(0.45), lineWidth: 1))
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: state)
        .accessibilityElement(children: .combine)
    }

    /// Enviado → Recebido → Feito, the reached steps lit.
    private var steps: some View {
        let names = ["Enviado", "Recebido", state.phase == .failed ? "Falhou" : "Feito"]
        return HStack(spacing: metrics.space(6)) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                if index > 0 {
                    Rectangle().fill(index <= state.step ? tint : palette.divider).frame(width: metrics.space(16), height: 1.5)
                }
                HStack(spacing: metrics.space(5)) {
                    Circle().fill(index <= state.step ? tint : palette.divider)
                        .frame(width: metrics.space(8), height: metrics.space(8))
                    Text(name)
                        .font(metrics.font(.caption).weight(index == state.step ? .semibold : .regular))
                        .foregroundStyle(index <= state.step ? palette.primaryText : palette.tertiaryText)
                }
            }
        }
        .fixedSize()
    }
}
