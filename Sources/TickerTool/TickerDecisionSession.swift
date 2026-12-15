import AppKit
import MiniBoxCore
import Observation

/// Identity is checked again against the store on every submission, including keyboard shortcuts.
@MainActor
final class TickerDecisionSession {
    struct Key: Equatable {
        let itemID: UUID
        let interactionID: String?
        let roundToken: UUID?
        let contentHash: String

        init(_ item: TickerItem) {
            itemID = item.id
            interactionID = item.interaction?.interactionID
            roundToken = item.interaction?.threadMessages.last?.id
            contentHash = TickerAILayerEngine.contentHash(for: item)
        }
    }

    @MainActor @Observable final class Draft {
        enum Field: Hashable { case note, form(String) }
        let key: Key
        var inputText = ""
        /// The note of a decision belongs to its question. Words typed after the answer are free and survive a new round.
        let isDecision: Bool
        private(set) var isSuperseded = false

        func supersede() {
            isSuperseded = true
            focusedField = nil
        }
        var preparedActionID: String?
        var formValues: [String: String] = [:]
        var checkedIDs: [String: Set<String>] = [:]
        var selectedChoices: [String: [String]] = [:]
        var selectedVisualVariantID: String?
        var visualPins: [TickerParsedVisualPin] = []
        var decisionAnswers: [String: TickerDecisionItemAnswer] = [:]
        var pendingInputActionID: String?
        var hasUnconfirmedObserverDraft = false
        var isSendingRemote = false
        var commitFeedback: String?
        var focusedField: Field?
        var selection: NSRange?
        var references: [MiniBoxContextReference] = []

        func attach(_ reference: MiniBoxContextReference) {
            guard !isSuperseded, reference.itemID != key.itemID else { return }
            references.removeAll { $0.source == reference.source && $0.itemID == reference.itemID }
            references.insert(reference, at: 0)
            if references.count > 12 { references.removeLast() }
        }

        init(key: Key, interaction: TickerInteractionState?, defaultVisualVariantID: String? = nil) {
            self.key = key
            isDecision = interaction?.effectiveStatus.isOpen == true
            selectedVisualVariantID = interaction?.response?.selectedVariantID ?? defaultVisualVariantID
            visualPins = interaction?.response?.visualPins ?? []
            if let existing = interaction?.response?.decisionAnswers, !existing.isEmpty {
                decisionAnswers = existing
            } else if let sheet = interaction?.decisionSheet, sheet.preselectNormalRecommendations {
                var initial: [String: TickerDecisionItemAnswer] = [:]
                for item in sheet.items where item.stakes == .normal {
                    initial[item.id] = TickerDecisionItemAnswer(choice: .accept)
                }
                decisionAnswers = initial
            }
            guard let interaction else { return }
            for block in interaction.blocks {
                switch block {
                case .checklist(let id, _, let items):
                    checkedIDs[id] = Set(interaction.response?.checkedIDs[id] ?? items.filter(\.checked).map(\.id))
                case .choiceGroup(let id, _, let options, let multi):
                    selectedChoices[id] = interaction.response?.selectedChoices[id] ?? (multi ? [] : options.prefix(1).map(\.id))
                case .textInput(let id, _, _, _, let value):
                    formValues[id] = interaction.response?.formValues[id] ?? value
                default: break
                }
            }
        }

        func prepare(_ reply: TickerDraftReply, for item: TickerItem) {
            guard !isSuperseded, item.isAnswerablePendingInteraction, key == Key(item),
                  item.interaction?.actions.contains(where: { $0.id == reply.actionID }) == true else { return }
            preparedActionID = reply.actionID
            inputText = reply.note
            hasUnconfirmedObserverDraft = true
            pendingInputActionID = nil
            commitFeedback = nil
        }

        /// The sender asked for words and not for a choice, so the words are the answer.
        static func replyAction(in actions: [TickerCardAction]) -> TickerCardAction? {
            actions.first { ["submit", "reply", "respond", "answer"].contains($0.id.lowercased()) && $0.style != .destructive }
        }

        /// Return never turns a note into an approval: "não publique" plus Enter must not press "Publicar".
        /// Only an action the user already chose, or a plain text reply, can leave from the keyboard.
        func keyboardAction(in actions: [TickerCardAction], command: Bool) -> TickerCardAction? {
            if let pendingInputActionID { return actions.first { $0.id == pendingInputActionID } }
            guard !hasUnconfirmedObserverDraft else { return nil }
            if let reply = Self.replyAction(in: actions) { return reply }
            guard command, inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return actions.first { $0.style == .primary } ?? actions.first
        }

        func discard() {
            preparedActionID = nil
            inputText = ""
            hasUnconfirmedObserverDraft = false
            commitFeedback = nil
        }
    }

    private var drafts: [UUID: Draft] = [:]
    weak var store: TickerStore?

    func draft(for item: TickerItem) -> Draft {
        let key = Key(item)
        if let existing = drafts[item.id], existing.key == key {
            if !existing.isSuperseded || store?.items.first(where: { $0.id == item.id }).map(Key.init) != key {
                return existing
            }
        }
        let draft = Draft(
            key: key,
            interaction: item.interaction,
            defaultVisualVariantID: item.visual?.visualMock?.variants.first?.id
        )
        // A frozen host must never replace another host's current draft.
        if let store, !store.items.contains(where: { $0.id == item.id && Key($0) == key }) {
            draft.supersede()
            return draft
        }
        if let old = drafts[item.id] {
            if !old.isDecision { draft.inputText = old.inputText }
            old.supersede()
        }
        drafts[item.id] = draft
        return draft
    }

    func reconcile(_ items: [TickerItem]) {
        for (id, draft) in drafts {
            guard let current = items.first(where: { $0.id == id && !$0.isExpired() }) else {
                draft.supersede()
                drafts[id] = nil
                continue
            }
            if !draft.isSuperseded, draft.key != Key(current), draft.isDecision { draft.supersede() }
        }
    }

    /// What the open card and a row of the Lista say when a response was not saved. Nil when it was.
    static func problem(_ result: TickerCommitResult) -> String? {
        switch result {
        case .committed, .alreadyResponded: nil
        case .conflict(let existing): "Já respondido com “\(existing.actionLabel)”."
        case .closed(.expired): "Esta pergunta expirou."
        case .closed, .invalidAction, .notFound: "Esta pergunta já foi encerrada."
        case .persistenceFailed(let reason): "Não consegui salvar: \(reason)"
        }
    }

    func commit(_ draft: Draft, actionID: String, explicitClick: Bool, store: TickerStore) -> TickerCommitResult? {
        guard !draft.isSuperseded, let id = draft.key.interactionID, let current = store.item(interactionID: id),
              current.streamID == nil, current.hasPendingInteraction, !current.isExpired(),
              draft.key == Key(current), drafts[current.id] === draft,
              let action = current.interaction?.action(id: actionID) else {
            draft.commitFeedback = "A solicitação mudou ou foi encerrada. Abra novamente para revisar."
            return nil
        }
        guard draft.preparedActionID == nil || draft.preparedActionID == actionID,
              explicitClick || !draft.hasUnconfirmedObserverDraft else {
            draft.commitFeedback = "Escolha um botão de ação para confirmar o envio."
            return nil
        }
        var decisionAnswersPayload: [String: TickerDecisionItemAnswer] = [:]
        var synthesizedDecisionSummary: String?
        if let sheet = current.interaction?.decisionSheet {
            let missing = sheet.items.filter { draft.decisionAnswers[$0.id] == nil }
            let invalidChanges = sheet.items.filter { item in
                guard let ans = draft.decisionAnswers[item.id] else { return false }
                return !ans.isValid
            }
            if !missing.isEmpty {
                let firstID = missing[0].id
                draft.commitFeedback = missing.count == 1
                    ? "Falta responder o item \(firstID) antes de enviar."
                    : "Faltam \(missing.count) decisões pendentes (começando por \(firstID))."
                return nil
            }
            if !invalidChanges.isEmpty {
                draft.commitFeedback = "Escreva como prefere alterar o item \(invalidChanges[0].id) antes de enviar."
                return nil
            }
            decisionAnswersPayload = draft.decisionAnswers
            synthesizedDecisionSummary = TickerDecisionSheetIngestion.formatSummary(answers: decisionAnswersPayload, sheet: sheet)
        }
        let note = draft.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = draft.formValues.sorted { $0.key < $1.key }
            .map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        let input = note.isEmpty ? (fallback ?? synthesizedDecisionSummary) : note
        let hasVisualFeedback = !draft.visualPins.isEmpty || !decisionAnswersPayload.isEmpty
        guard !action.requiresInput || input != nil || hasVisualFeedback else {
            draft.pendingInputActionID = actionID
            draft.commitFeedback = "Digite uma nota ou adicione um pin no mock para enviar."
            return nil
        }
        let result = TickerResponseBroker.shared.commitResponse(
            interactionID: id,
            actionID: actionID,
            inputText: input,
            formValues: draft.formValues,
            checkedIDs: draft.checkedIDs.mapValues { $0.sorted() },
            selectedChoices: draft.selectedChoices,
            selectedVariantID: draft.selectedVisualVariantID,
            visualPins: draft.visualPins,
            decisionAnswers: decisionAnswersPayload,
            store: store
        )
        if case .committed = result {
            draft.preparedActionID = nil
            draft.hasUnconfirmedObserverDraft = false
            draft.inputText = ""
            draft.focusedField = nil
        }
        return result
    }
}
