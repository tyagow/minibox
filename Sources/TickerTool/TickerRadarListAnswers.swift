import MiniBoxCore
import SwiftUI

/// One answer button of a "Precisa de você" row in the Lista.
/// `send` answers from the row through the open card's own commit; `openCard` opens the card to answer there.
struct TickerListAnswer: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable { case send, openCard }
    /// The action id, or `responder` for the single button that opens the card.
    let id: String
    let label: String
    let kind: Kind
    let isPrimary: Bool

    static let respond = TickerListAnswer(id: "responder", label: "Responder", kind: .openCard, isPrimary: false)
}

/// What happened to an answer sent from a row of the Lista, in the Teatro's words.
enum TickerInlineSend: Equatable, Sendable {
    /// The click waits in its undo window (`TickerChoiceUndo`); nothing was sent yet.
    case pending
    case sending, sent
    case failed(String)
}

/// What a row of the Lista shows under its title. Every line comes from the item and its reading; nothing is written here.
struct TickerListRowContent: Equatable {
    static let maxFacts = 3
    /// One plain line: the sender's reply to the user, else the reading's sentence, else the report's own first sentence.
    let summary: String?
    /// At most three numbers the report or its reading carry, each with its name.
    let facts: [MiniBoxReading.Fact]
    /// What the reading found missing, for "Falta: …".
    let missing: [String]

    init(title: String, news: String?, reading: MiniBoxReading?, digest: TickerReportDigest?,
         showsSummary: Bool = true, showsMissing: Bool = true) {
        let sentence = (news ?? reading?.sentence ?? digest?.sentence)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let sentence, !sentence.isEmpty, sentence != title, news != nil || showsSummary { summary = sentence } else { summary = nil }
        facts = showsSummary ? Array((digest?.metrics ?? []).prefix(Self.maxFacts)) : []
        missing = showsMissing ? (reading?.missing ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } : []
    }
}

extension TickerHUDController {
    /// Where a row of the Lista sits. A row answered from the Lista stays in "Precisa de você" while it says it was sent.
    func listPlacement(_ item: TickerItem) -> TickerPlacement {
        inlineSends[item.id] == .sent ? .needsYou : reader.placement(item)
    }

    /// The answers a "Precisa de você" row offers. The item's own buttons only for a plain question the reading
    /// understood and found complete; anything else is one "Responder" that opens the card.
    /// An action that needs typed words or a confirmation opens the card instead of answering from the row.
    func listAnswers(_ item: TickerItem) -> [TickerListAnswer] {
        guard item.isAnswerablePendingInteraction, let interaction = item.interaction else { return [] }
        let draft = store.decisions.draft(for: item)
        guard item.streamID == nil, item.visual == nil, interaction.blocks.isEmpty, interaction.input == nil,
              interaction.decisionSheet == nil, (1...3).contains(interaction.actions.count),
              !TickerProtocolContract.requiresEvidence(for: item),
              let reading = reader.reading(for: item), reading.missing.isEmpty, !reading.isPartial,
              !draft.hasUnconfirmedObserverDraft, draft.inputText.isEmpty,
              TickerPassiveDecisionAdapter.analyze(item) == nil else { return [.respond] }
        let primary = interaction.actions.first { $0.style == .primary }?.id ?? interaction.actions[0].id
        return interaction.actions.map { action in
            TickerListAnswer(id: action.id, label: action.label,
                             kind: action.requiresInput || action.requiresConfirmation ? .openCard : .send,
                             isPrimary: action.id == primary)
        }
    }

    /// Answers from a row of the Lista with the same commit the open card makes: same draft, action id and broker.
    /// The click first waits in its undo window ("Enviando “Publicar”… Desfazer"); the commit runs when it ends.
    /// Opens the card for an answer the row cannot send. Returns what the row should say.
    @discardableResult
    func answerInline(_ item: TickerItem, _ answer: TickerListAnswer) -> TickerInlineSend? {
        guard answer.kind == .send, listAnswers(item).contains(answer) else {
            open(item)
            return nil
        }
        if inlineSends[item.id] == .sending { return .sending }
        if choiceUndo.pending[item.id] != nil { return .pending }
        let choice = TickerPendingChoice(itemID: item.id, actionID: answer.id, label: answer.label, variantID: nil,
                                         variantLetter: nil, previousVariantID: nil, startedAt: choiceUndo.now(),
                                         duration: TickerChoiceUndo.window)
        choiceUndo.schedule(choice) { [weak self] in self?.commitInline(item, answer) }
        return .pending
    }

    /// The end of the undo window of a row: the commit the row used to make on the click.
    @discardableResult
    func commitInline(_ item: TickerItem, _ answer: TickerListAnswer) -> TickerInlineSend {
        if inlineSends[item.id] == .sending { return .sending }
        inlineSends[item.id] = .sending
        let draft = store.decisions.draft(for: item)
        let outcome: TickerInlineSend
        if let result = store.decisions.commit(draft, actionID: answer.id, explicitClick: true, store: store) {
            outcome = TickerDecisionSession.problem(result).map { .failed($0) } ?? .sent
        } else {
            outcome = .failed(draft.commitFeedback ?? "Tente de novo.")
        }
        inlineSends[item.id] = outcome
        if outcome == .sent {
            didRespond(to: item.id)
            releaseInlineSend(item.id)
        }
        return outcome
    }

    /// The sent row leaves "Precisa de você" after a moment, so the confirmation is read before it moves.
    func releaseInlineSend(_ id: UUID, after delay: Duration = .milliseconds(1600)) {
        inlineSendTasks[id]?.cancel()
        inlineSendTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            if inlineSends[id] == .sent { inlineSends[id] = nil }
            inlineSendTasks[id] = nil
        }
    }
}

/// The answers of a "Precisa de você" row in the Lista: the item's own buttons (primary filled, the others quiet),
/// then the Teatro's send line, or the delivery receipt once sent.
struct TickerListAnswerBar: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let controller: TickerHUDController
    let item: TickerItem
    /// Wide rows put the bar on the right; narrow rows put it under the text.
    let trailing: Bool

    var body: some View {
        let current = controller.store.items.first { $0.id == item.id } ?? item
        let send = controller.inlineSends[item.id]
        let waiting = controller.choiceUndo.pending[item.id]
        VStack(alignment: trailing ? .trailing : .leading, spacing: metrics.space(8)) {
            if send == .sent, let receipt = TickerTheaterAnswerState.evaluate(current.interaction, sender: current.source) {
                sent(receipt.evaluation)
            } else if let waiting {
                TickerUndoChoiceBar(choice: waiting, large: true) { controller.choiceUndo.cancel(item.id) }
                    .transition(.opacity)
            } else {
                TickerCardActionFlowLayout(spacing: metrics.space(12), lineSpacing: metrics.space(10)) {
                    ForEach(controller.listAnswers(current)) { answer in
                        button(answer, disabled: send == .sending)
                    }
                }
                if case .failed(let reason) = send {
                    TheaterSendLine(state: .failed(reason), idle: "")
                        .multilineTextAlignment(trailing ? .trailing : .leading)
                } else if send == .sending {
                    TheaterSendLine(state: .sending, idle: "")
                }
            }
        }
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: send)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: waiting)
    }

    private func button(_ answer: TickerListAnswer, disabled: Bool) -> some View {
        let token = MiniBoxTheme.actionToken(for: answer.isPrimary ? .primaryMint : .secondary)
        return Button { controller.answerInline(item, answer) } label: {
            Text(answer.label).font(metrics.font(16, weight: .semibold))
                .foregroundStyle(token.foregroundColor).lineLimit(1)
                .padding(.horizontal, metrics.space(22))
                .frame(minWidth: metrics.space(116), minHeight: metrics.controlHeight(38))
                .background {
                    Capsule().fill(answer.isPrimary ? RadarGlass.pearl : RadarGlass.smoke)
                        .overlay(Capsule().strokeBorder(MiniBoxTheme.GlassShell.composerRim, lineWidth: 0.75))
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize()
        .disabled(disabled)
        .help(answer.kind == .openCard ? "Abrir a mensagem para responder" : "Enviar “\(answer.label)” a \(item.source)")
        .accessibilityHint(answer.kind == .openCard ? "Abre a mensagem" : "Envia a resposta")
    }

    private func sent(_ evaluation: TickerDeliveryPhase.Evaluation) -> some View {
        let style = MiniBoxTheme.VetoGlass.deliveryToneStyle(for: evaluation.tone)
        return HStack(spacing: metrics.space(8)) {
            Image(systemName: evaluation.symbolName).font(metrics.iconFont(13, weight: .semibold))
                .foregroundStyle(style.badgeInkColor)
                .frame(width: metrics.space(26), height: metrics.space(26))
                .background(style.badgeFillColor, in: Circle())
            Text(evaluation.shortLabel).font(metrics.font(15, weight: .semibold)).foregroundStyle(style.inkColor)
        }
        .frame(minHeight: metrics.controlHeight(38))
        .accessibilityElement(children: .combine)
        .transition(.opacity)
    }
}
