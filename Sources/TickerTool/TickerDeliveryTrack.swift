import MiniBoxCore
import SwiftUI

/// Optional handler wired after Astra's merge to reroute an unclaimed answer to another active agent session.
public typealias TickerDeliveryRerouteAction = @MainActor @Sendable (TickerItem, TickerUserResponse) -> Void

private struct TickerDeliveryRerouteKey: EnvironmentKey {
    static let defaultValue: TickerDeliveryRerouteAction? = nil
}

public extension EnvironmentValues {
    /// When nil, the "Enviar a outra sessão ativa" recovery button is hidden.
    var tickerDeliveryReroute: TickerDeliveryRerouteAction? {
        get { self[TickerDeliveryRerouteKey.self] }
        set { self[TickerDeliveryRerouteKey.self] = newValue }
    }
}

/// Compact 5-step delivery track (Enviado → Na fila → Entregue → Recebido → Feito) with exact reached timestamps,
/// tone-highlighted current step, truthful pt-BR sentence, and post-deadline escalation actions.
/// Designed for Vidro, Fosco and Sólido glass modes. In a narrow column the rail drops seconds, then steps its text one
/// size down, then keeps only the markers and one line for the current step, and leaves the rail out when not even the markers
/// fit: no step text ever shrinks or touches its neighbour.
public struct TickerDeliveryTrack: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showReroutePicker = false

    public let evaluation: TickerDeliveryPhase.Evaluation
    public var isWaking: Bool
    public var isCopied: Bool
    public var rerouteSessions: [TickerRerouteSession]
    public var rerouteFeedback: TickerRerouteFeedback?
    public var onWake: (() -> Void)?
    public var onReroute: (() -> Void)?
    public var onRerouteToSession: ((String) -> Void)?
    public var onCopy: (() -> Void)?

    public init(
        evaluation: TickerDeliveryPhase.Evaluation,
        isWaking: Bool = false,
        isCopied: Bool = false,
        rerouteSessions: [TickerRerouteSession] = [],
        rerouteFeedback: TickerRerouteFeedback? = nil,
        onWake: (() -> Void)? = nil,
        onReroute: (() -> Void)? = nil,
        onRerouteToSession: ((String) -> Void)? = nil,
        onCopy: (() -> Void)? = nil
    ) {
        self.evaluation = evaluation
        self.isWaking = isWaking
        self.isCopied = isCopied
        self.rerouteSessions = rerouteSessions
        self.rerouteFeedback = rerouteFeedback
        self.onWake = onWake
        self.onReroute = onReroute
        self.onRerouteToSession = onRerouteToSession
        self.onCopy = onCopy
    }

    private var style: MiniBoxTheme.DeliveryToneStyle {
        MiniBoxTheme.VetoGlass.deliveryToneStyle(for: evaluation.tone)
    }

    private var horizontalPadding: CGFloat {
        metrics.space(12)
    }

    private var hasRerouteAction: Bool {
        (!rerouteSessions.isEmpty && onRerouteToSession != nil) || onReroute != nil
    }

    private var hasRecoveryActions: Bool {
        evaluation.needsEscalation && (onWake != nil || hasRerouteAction || onCopy != nil)
    }

    public var body: some View {
        if evaluation.showsTrack {
            answerCard
                .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: evaluation.phase)
        } else {
            compactQuestionLine
        }
    }

    // MARK: - Question states (pending / expired / cancelled)

    private var compactQuestionLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: metrics.space(6)) {
            Image(systemName: evaluation.symbolName)
                .font(metrics.iconFont(11, weight: .semibold))
                .foregroundStyle(style.inkColor)
                .accessibilityHidden(true)
            Text(evaluation.text)
                .font(metrics.font(.callout))
                .foregroundStyle(evaluation.tone == .live ? style.inkColor : MiniBoxTheme.VetoGlass.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Answer delivery track card

    private var answerCard: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            statusHeader
            // The first form whose widest step text, plus a gap, fits a fifth of the column. Every form keeps its ideal
            // height, so a parent stack short on height grows the card instead of squeezing the rail.
            ViewThatFits(in: .horizontal) {
                ForEach(TickerDeliveryRail.RailForm.allCases, id: \.self) { form in
                    TickerDeliveryRail(evaluation: evaluation, form: form)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, metrics.space(10))
                }
                // Not even the markers fit: the sentence above says it alone.
                Color.clear
                    .frame(width: 0, height: 0)
            }
            if hasRecoveryActions {
                escalationActions
                    .padding(.top, metrics.space(10))
                if showReroutePicker, !rerouteSessions.isEmpty, let onRerouteToSession {
                    rerouteSessionList(sessions: rerouteSessions, action: onRerouteToSession)
                        .padding(.top, metrics.space(6))
                }
                if let feedback = rerouteFeedback {
                    rerouteFeedbackLine(feedback)
                        .padding(.top, metrics.space(6))
                }
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, metrics.space(10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MiniBoxTheme.VetoGlass.row, in: shape)
        .overlay(
            shape.strokeBorder(
                evaluation.tone == .attention || evaluation.tone == .failed
                    ? style.borderColor
                    : MiniBoxTheme.VetoGlass.hairline.opacity(0.65),
                lineWidth: evaluation.tone == .attention || evaluation.tone == .failed ? 1 : 0.75
            )
            .allowsHitTesting(false)
        )
    }

    @ViewBuilder
    private var statusHeader: some View {
        if evaluation.tone == .attention {
            // High-contrast amber badge with dark ink (R18: never white text on amber).
            let badge = HStack(spacing: metrics.space(4)) {
                Image(systemName: evaluation.symbolName)
                    .font(metrics.iconFont(10.5, weight: .bold))
                Text("Atenção")
                    .font(metrics.font(.micro).weight(.bold))
                    .lineLimit(1)
            }
            .foregroundStyle(style.badgeInkColor)
            .padding(.horizontal, metrics.space(7))
            .padding(.vertical, metrics.space(3))
            .background(style.badgeFillColor, in: Capsule())
            .fixedSize(horizontal: true, vertical: false)

            let sentence = Text(evaluation.text)
                .font(metrics.font(.callout).weight(.medium))
                .foregroundStyle(style.inkColor)
                .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: metrics.space(8)) {
                    badge
                    sentence.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: metrics.space(6)) {
                    badge
                    sentence
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: metrics.space(7)) {
                Image(systemName: evaluation.symbolName)
                    .font(metrics.iconFont(12, weight: .semibold))
                    .foregroundStyle(style.inkColor)
                    .accessibilityHidden(true)
                Text(evaluation.text)
                    .font(metrics.font(.callout).weight(.medium))
                    .foregroundStyle(
                        evaluation.tone == .info
                            ? MiniBoxTheme.VetoGlass.primary
                            : style.inkColor
                    )
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Escalation actions (only at `unclaimed`)

    private var escalationActions: some View {
        TickerCardActionFlowLayout(spacing: metrics.space(8), lineSpacing: metrics.space(6)) {
            if let onWake {
                recoveryButton(
                    title: isWaking ? "Chamando a IA no T3…" : "Chamar a IA no T3",
                    symbol: "paperplane.circle.fill",
                    role: .warning,
                    disabled: isWaking,
                    action: onWake
                )
            }
            if !rerouteSessions.isEmpty, onRerouteToSession != nil {
                recoveryButton(
                    title: "Enviar a outra sessão ativa",
                    symbol: "arrow.triangle.branch",
                    role: .secondary
                ) {
                    withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.fade) {
                        showReroutePicker.toggle()
                    }
                }
            } else if let onReroute {
                recoveryButton(
                    title: "Enviar a outra sessão ativa",
                    symbol: "arrow.triangle.branch",
                    role: .secondary,
                    action: onReroute
                )
            }
            if let onCopy {
                recoveryButton(
                    title: isCopied ? "Copiado" : "Copiar com contexto",
                    symbol: isCopied ? "checkmark" : "doc.on.doc",
                    role: isCopied ? .positive : .secondary,
                    action: onCopy
                )
            }
        }
    }

    private func recoveryButton(
        title: String,
        symbol: String,
        role: MiniBoxTheme.ActionRole,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let token = MiniBoxTheme.actionToken(for: role)
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        return Button(action: action) {
            HStack(spacing: metrics.space(5)) {
                Image(systemName: symbol)
                    .font(metrics.iconFont(11, weight: .semibold))
                Text(title)
                    .font(metrics.font(.caption).weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(token.foregroundColor)
            .padding(.horizontal, metrics.space(10))
            .frame(minHeight: metrics.controlHeight(28))
            .background(token.backgroundColor, in: shape)
            .overlay(shape.strokeBorder(token.borderColor, lineWidth: 0.75))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.65 : 1)
    }

    private func rerouteSessionList(
        sessions: [TickerRerouteSession],
        action: @escaping (String) -> Void
    ) -> some View {
        let token = MiniBoxTheme.actionToken(for: .secondary)
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        return VStack(alignment: .leading, spacing: metrics.space(4)) {
            Text("Sessões ativas")
                .font(metrics.font(.micro).weight(.semibold))
                .foregroundStyle(MiniBoxTheme.VetoGlass.tertiary)
            TickerCardActionFlowLayout(spacing: metrics.space(6), lineSpacing: metrics.space(6)) {
                ForEach(sessions) { session in
                    Button {
                        showReroutePicker = false
                        action(session.principalID)
                    } label: {
                        HStack(spacing: metrics.space(5)) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(metrics.iconFont(10, weight: .semibold))
                            Text(sessionMenuLabel(session))
                                .font(metrics.font(.caption).weight(.medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(token.foregroundColor)
                        .padding(.horizontal, metrics.space(8))
                        .frame(minHeight: metrics.controlHeight(26))
                        .background(token.backgroundColor, in: shape)
                        .overlay(shape.strokeBorder(token.borderColor, lineWidth: 0.75))
                        .contentShape(shape)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func sessionMenuLabel(_ session: TickerRerouteSession) -> String {
        guard session.lastSeen > .distantPast else { return session.displayName }
        let age = TickerDeliveryPhase.relativeAgo(since: session.lastSeen, now: Date())
        return "\(session.displayName) · ativa \(age)"
    }

    private func rerouteFeedbackLine(_ feedback: TickerRerouteFeedback) -> some View {
        let feedbackStyle = MiniBoxTheme.VetoGlass.deliveryToneStyle(for: feedback.succeeded ? .queued : .attention)
        return HStack(alignment: .firstTextBaseline, spacing: metrics.space(6)) {
            Image(systemName: feedback.succeeded ? "arrow.triangle.branch" : feedbackStyle.symbolName)
                .font(metrics.iconFont(11, weight: .semibold))
                .foregroundStyle(feedbackStyle.inkColor)
                .accessibilityHidden(true)
            Text(feedback.message)
                .font(metrics.font(.caption).weight(.medium))
                .foregroundStyle(feedbackStyle.inkColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The 5-step rail of `TickerDeliveryTrack` in one `RailForm`. Its own view so it reads the text size where it is drawn.
struct TickerDeliveryRail: View {
    @Environment(\.miniboxScale) private var metrics
    let evaluation: TickerDeliveryPhase.Evaluation
    let form: RailForm

    private var style: MiniBoxTheme.DeliveryToneStyle {
        MiniBoxTheme.VetoGlass.deliveryToneStyle(for: evaluation.tone)
    }

    /// How much text each step shows, widest first.
    enum RailForm: CaseIterable {
        /// Label and time with seconds, today's sizes.
        case full
        /// Label and hours:minutes.
        case shortTime
        /// Label and time with seconds, one size down.
        case smaller
        /// Label and hours:minutes, one size down.
        case smallerShortTime
        /// Markers only, with the current step's label and time on one line below.
        case markers

        var showsStepText: Bool { self != .markers }
        var dropsSeconds: Bool { self == .shortTime || self == .smallerShortTime }
        var labelSize: CGFloat { self == .smaller || self == .smallerShortTime ? 9 : MiniBoxScaleMetrics.Style.micro.rawValue }
        var timeSize: CGFloat { self == .smaller || self == .smallerShortTime ? 8 : 9 }
    }

    /// "21:48:46" → "21:48"; anything else ("—") stays.
    static func shortTime(_ time: String) -> String {
        let parts = time.split(separator: ":")
        guard parts.count == 3 else { return time }
        return parts.prefix(2).joined(separator: ":")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            TickerDeliveryEqualColumns(gap: metrics.space(4)) {
                ForEach(Array(evaluation.steps.enumerated()), id: \.element.id) { index, step in
                    stepColumn(step, index: index, form: form)
                }
            }
            if !form.showsStepText, let step = evaluation.steps.last(where: \.isReached) {
                currentStepLine(step)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(trackAccessibilitySummary)
    }

    private func currentStepLine(_ step: TickerDeliveryStep) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: metrics.space(6)) {
            Text(step.label)
                .font(metrics.font(.micro).weight(.semibold))
                .foregroundStyle(stepLabelColor(step))
            if let time = step.formattedTime {
                Text(time)
                    .font(metrics.font(9, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(step.state == .current ? style.inkColor : MiniBoxTheme.VetoGlass.tertiary)
            }
        }
        .lineLimit(1)
    }

    private func stepColumn(_ step: TickerDeliveryStep, index: Int, form: RailForm) -> some View {
        let total = evaluation.steps.count
        let leadingActive = index > 0 && step.isReached
        let trailingActive = index + 1 < total && evaluation.steps[index + 1].isReached
        let placeholder = form.dropsSeconds ? "00:00" : "00:00:00"

        return VStack(spacing: metrics.space(4)) {
            HStack(spacing: 0) {
                connector(visible: index > 0, active: leadingActive)
                stepMarker(step)
                connector(visible: index + 1 < total, active: trailingActive)
            }
            .frame(height: metrics.icon(18))

            if form.showsStepText {
                // No `minimumScaleFactor`: a column too narrow for its words makes the rail pick a smaller form.
                Text(step.label)
                    .font(metrics.font(form.labelSize, weight: step.state == .current ? .semibold : .regular))
                    .foregroundStyle(stepLabelColor(step))
                    .lineLimit(1)

                Group {
                    if let time = step.formattedTime {
                        Text(form.dropsSeconds ? Self.shortTime(time) : time)
                            .foregroundStyle(step.state == .current ? style.inkColor : MiniBoxTheme.VetoGlass.tertiary)
                    } else {
                        Text(placeholder)
                            .hidden()
                            .accessibilityHidden(true)
                    }
                }
                .font(metrics.font(form.timeSize, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func connector(visible: Bool, active: Bool) -> some View {
        if visible {
            Rectangle()
                .fill(active ? style.dotColor.opacity(0.85) : MiniBoxTheme.VetoGlass.hairline.opacity(0.5))
                .frame(height: active ? 1.5 : 1)
                .frame(maxWidth: .infinity)
        } else {
            Color.clear
                .frame(height: 1)
                .frame(maxWidth: .infinity)
        }
    }

    private var markerSymbolName: String {
        if evaluation.tone == .attention {
            return "exclamationmark.triangle.fill"
        }
        switch evaluation.phase {
        case .sent: return "paperplane.fill"
        case .waking: return evaluation.symbolName == MiniBoxTheme.DeliveryTone.queued.symbolName ? "clock" : "paperplane.fill"
        case .queued: return "clock"
        case .unclaimed: return "exclamationmark.triangle.fill"
        case .delivered: return "arrow.down"
        case .received, .completed: return "checkmark"
        case .failed: return "xmark"
        case .pending, .expired, .cancelled: return evaluation.symbolName
        }
    }

    @ViewBuilder
    private func stepMarker(_ step: TickerDeliveryStep) -> some View {
        switch step.state {
        case .current:
            ZStack {
                Circle()
                    .fill(style.badgeFillColor)
                Circle()
                    .strokeBorder(style.dotColor, lineWidth: 1.25)
                Image(systemName: markerSymbolName)
                    .font(metrics.iconFont(9, weight: .bold))
                    .foregroundStyle(style.badgeInkColor)
            }
            .frame(width: metrics.icon(18), height: metrics.icon(18))
        case .reached:
            Circle()
                .fill(style.dotColor)
                .frame(width: metrics.icon(8), height: metrics.icon(8))
        case .upcoming:
            Circle()
                .strokeBorder(MiniBoxTheme.VetoGlass.hairline, lineWidth: 1.25)
                .frame(width: metrics.icon(8), height: metrics.icon(8))
        }
    }

    private func stepLabelColor(_ step: TickerDeliveryStep) -> Color {
        switch step.state {
        case .current:
            style.inkColor
        case .reached:
            MiniBoxTheme.VetoGlass.secondary
        case .upcoming:
            MiniBoxTheme.VetoGlass.tertiary
        }
    }

    private var trackAccessibilitySummary: String {
        evaluation.steps.filter(\.isReached).map { step in
            if step.timestamp != nil, let time = step.formattedTime {
                return "\(step.label) às \(time)"
            }
            return step.label
        }.joined(separator: ", ")
    }
}

/// Persistent bar/Radar attention row for an escalated, unreceipted answer.
/// Pairs Obsidian dark ink (`#071013`) with amber fill (R18) and stays visible until a receipt arrives or Tiago dismisses it.
public struct TickerOverdueAttentionRow: View {
    @Environment(\.miniboxScale) private var metrics

    public let source: String
    public let evaluation: TickerDeliveryPhase.Evaluation
    public let extraCount: Int
    public var compact: Bool
    public let onOpen: () -> Void
    public let onDismiss: () -> Void

    public init(
        source: String,
        evaluation: TickerDeliveryPhase.Evaluation,
        extraCount: Int = 0,
        compact: Bool = false,
        onOpen: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.source = source
        self.evaluation = evaluation
        self.extraCount = max(0, extraCount)
        self.compact = compact
        self.onOpen = onOpen
        self.onDismiss = onDismiss
    }

    private var style: MiniBoxTheme.DeliveryToneStyle {
        MiniBoxTheme.VetoGlass.deliveryToneStyle(for: .attention)
    }

    public var body: some View {
        if compact {
            compactRow
        } else {
            fullRow
        }
    }

    private var fullRow: some View {
        HStack(spacing: metrics.space(8)) {
            Button(action: onOpen) {
                HStack(spacing: metrics.space(7)) {
                    HStack(spacing: metrics.space(4)) {
                        Image(systemName: style.symbolName)
                            .font(metrics.iconFont(10, weight: .bold))
                        Text("Atenção")
                            .font(metrics.font(.micro).weight(.bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(style.badgeInkColor)
                    .padding(.horizontal, metrics.space(7))
                    .padding(.vertical, metrics.space(2))
                    .background(style.badgeFillColor, in: Capsule())
                    .fixedSize()

                    Text(source)
                        .font(metrics.font(.callout).weight(.semibold))
                        .foregroundStyle(MiniBoxTheme.VetoGlass.primary)
                        .lineLimit(1)
                        .fixedSize()

                    Text(evaluation.text)
                        .font(metrics.font(.callout).weight(.medium))
                        .foregroundStyle(style.inkColor)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if extraCount > 0 {
                        Text("+\(extraCount)")
                            .font(metrics.font(.micro).weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(style.inkColor)
                            .fixedSize()
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(source): \(evaluation.text)")
            .accessibilityLabel("Atenção: \(source), \(evaluation.text)")

            dismissButton(size: 24, iconSize: 10)
        }
    }

    private var compactRow: some View {
        HStack(spacing: metrics.space(4)) {
            Button(action: onOpen) {
                HStack(spacing: metrics.space(5)) {
                    Image(systemName: style.symbolName)
                        .font(metrics.iconFont(10, weight: .bold))
                    Text(extraCount > 0 ? "\(source) · \(evaluation.shortLabel) +\(extraCount)" : "\(source) · \(evaluation.shortLabel)")
                        .font(metrics.font(.micro).weight(.bold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .foregroundStyle(style.badgeInkColor)
                .padding(.horizontal, metrics.space(8))
                .frame(height: metrics.controlHeight(24))
                .background(style.badgeFillColor, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Resposta sem confirmação: \(source) — \(evaluation.text)")
            .accessibilityLabel("Atenção: \(source), \(evaluation.text)")

            dismissButton(size: 22, iconSize: 9.5)
        }
    }

    private func dismissButton(size: CGFloat, iconSize: CGFloat) -> some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(metrics.iconFont(iconSize, weight: .bold))
                .foregroundStyle(style.inkColor)
                .frame(width: metrics.controlHeight(size), height: metrics.controlHeight(size))
                .background(MiniBoxTheme.VetoGlass.row, in: Circle())
                .overlay(Circle().strokeBorder(style.borderColor, lineWidth: 0.75))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: "Dispensar aviso de entrega")
    }
}

/// Equal columns, each at least as wide as the widest column's content plus `gap`. Its ideal width is that sum, so a
/// `ViewThatFits` around it moves to a smaller form before any two neighbours' words come closer than `gap`.
struct TickerDeliveryEqualColumns: Layout {
    var gap: CGFloat

    private func widest(_ subviews: Subviews) -> CGFloat {
        subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let ideal = (widest(subviews) + gap) * CGFloat(subviews.count)
        let width = proposal.width.map { $0.isFinite ? max($0, 0) : ideal } ?? ideal
        let column = width / CGFloat(subviews.count)
        let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let column = bounds.width / CGFloat(subviews.count)
        for (index, subview) in subviews.enumerated() {
            subview.place(
                at: CGPoint(x: bounds.minX + column * (CGFloat(index) + 0.5), y: bounds.minY),
                anchor: .top,
                proposal: ProposedViewSize(width: column, height: nil)
            )
        }
    }
}
