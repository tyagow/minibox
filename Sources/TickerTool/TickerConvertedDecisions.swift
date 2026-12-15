import AppKit
import Foundation
import MiniBoxCore
import SwiftUI

/// What happened when Tiago sent the answers of a converted sheet.
enum TickerConvertedCommit: Equatable, Sendable {
    case committed(TickerUserResponse)
    /// Nothing left: an item is unanswered or a change has no words. The sheet stays as it is.
    case needsAnswers(String)
    case failed(String)
}

extension TickerResponseBroker {
    /// Sends the answers to decisions an agent wrote as prose, with the same `decision_answers` a real decision sheet
    /// sends, plus `converted_from_text`. Works on a card with no question (it opens a conversation, like a typed reply)
    /// and on one whose only button is "Enviar dúvida". The card keeps the sheet, so it shows what was answered.
    func commitConvertedDecisions(
        itemID: UUID, answers: [String: TickerDecisionItemAnswer], note: String? = nil, store: TickerStore = .shared
    ) -> TickerConvertedCommit {
        guard let item = store.items.first(where: { $0.id == itemID }), item.canReachSender,
              let hint = TickerPassiveDecisionAdapter.analyze(item) else {
            return .failed("Esta mensagem não recebe mais respostas.")
        }
        let sheet = TickerPassiveDecisionAdapter.convertedSheet(for: hint)
        if let problem = TickerPassiveDecisionAdapter.answerProblem(sheet: sheet, answers: answers) {
            return .needsAnswers(problem)
        }
        let kept = answers.filter { entry in sheet.items.contains { $0.id == entry.key } }
        if item.interaction?.effectiveStatus.isOpen != true {
            guard store.openConversation(itemID: itemID) else { return .failed(store.lastPersistenceError ?? "Não consegui salvar.") }
        }
        guard let id = store.items.first(where: { $0.id == itemID })?.interaction?.interactionID,
              store.updateInteraction(interactionID: id, { $0.decisionSheet = sheet }) != nil else {
            store.restore(item)
            return .failed(store.lastPersistenceError ?? "Não consegui salvar.")
        }
        let summary = TickerDecisionSheetIngestion.formatSummary(answers: kept, sheet: sheet)
        let words = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let result = commitResponse(
            interactionID: id, actionID: TickerCardAction.convertedDecisions.id,
            inputText: words.isEmpty ? summary : words + "\n\n" + summary, decisionAnswers: kept,
            convertedDecisions: TickerPassiveDecisionAdapter.convertedDecisions(for: hint), store: store
        )
        if case .committed(let response) = result { return .committed(response) }
        store.restore(item)
        return .failed(TickerDecisionSession.problem(result) ?? "Esta pergunta já foi encerrada.")
    }
}

/// The decisions an agent sent as numbered text, in the same native sheet as a real decision sheet.
/// One quiet line says MiniBox organized them. Nothing leaves before Tiago presses the send button.
struct TickerConvertedDecisionsView: View {
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let sheet: TickerParsedDecisionSheet
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    @Bindable var draft: TickerDecisionSession.Draft
    @State private var feedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            Text(TickerPassiveDecisionAdapter.convertedNotice(source: item.source))
                .font(metrics.font(11.5))
                .foregroundStyle(palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            MiniBoxDecisionSheetView(
                sheet: TickerReadingView.decisionSheet(from: sheet),
                answers: TickerReadingView.decisionAnswersBinding(for: draft),
                isTheaterMode: false,
                accent: controller.config.accentSwatch.color
            )
            .disabled(!item.canReachSender)
            footer
        }
        .onChange(of: draft.decisionAnswers) { feedback = nil }
    }

    @ViewBuilder private var footer: some View {
        if item.canReachSender {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: metrics.space(12)) {
                    caption
                    Spacer(minLength: metrics.space(8))
                    sendButton
                }
                VStack(alignment: .leading, spacing: metrics.space(8)) {
                    sendButton
                    caption
                }
            }
        } else {
            Text("\(item.source) não recebe respostas por aqui.")
                .font(metrics.font(12))
                .foregroundStyle(palette.secondaryText)
        }
    }

    @ViewBuilder private var caption: some View {
        if let feedback {
            Text(feedback)
                .font(metrics.font(12, weight: .medium))
                .foregroundStyle(RadarGlass.amber)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Color.clear.frame(width: 0, height: 0)
        }
    }

    private var sendButton: some View {
        let state = TickerPassiveDecisionAdapter.submitLabel(sheet: sheet, answers: draft.decisionAnswers)
        let token = MiniBoxTheme.actionToken(for: state.ready ? .primaryMint : .warning)
        return Button(action: send) {
            Text(state.label)
                .font(metrics.font(13.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(token.foregroundColor)
                .padding(.horizontal, metrics.space(16))
                .frame(minHeight: metrics.controlHeight(36))
                .background(token.backgroundColor, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(state.ready ? "Enviar as respostas para \(item.source)" : "Responda cada decisão antes de enviar")
        .accessibilityLabel(state.label)
    }

    private func send() {
        let answers = draft.decisionAnswers
        switch TickerResponseBroker.shared.commitConvertedDecisions(itemID: item.id, answers: answers, store: controller.store) {
        case .committed:
            feedback = nil
            controller.didRespond(to: item.id)
            ToastHUD.shared.show(title: "Decisões enviadas", subtitle: "\(item.source) recebe as \(answers.count) respostas.",
                                 symbolName: "checkmark.circle", accent: MiniBoxTheme.signalGreen)
        case .needsAnswers(let problem), .failed(let problem):
            feedback = problem
        }
    }
}
