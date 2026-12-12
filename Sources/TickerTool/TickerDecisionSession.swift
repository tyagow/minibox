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
        var inputText = "" {
            didSet { if oldValue != inputText { refinementID = nil } }
        }
        private(set) var isSuperseded = false

        func supersede() {
            isSuperseded = true
            refinementID = nil
            focusedField = nil
        }
        @ObservationIgnored private weak var dictation: TickerVoiceInputController?
        var isDictating: Bool { dictation?.state.isListening == true || dictation?.state == .requestingPermission }
        private var refinementID: UUID?
        var preparedActionID: String? {
            didSet { refinementID = nil }
        }
        var formValues: [String: String] = [:]
        var checkedIDs: [String: Set<String>] = [:]
        var selectedChoices: [String: [String]] = [:]
        var pendingInputActionID: String?
        var hasUnconfirmedObserverDraft = false
        var stagedObserverNote: TickerStagedReply?
        var commitFeedback: String?
        var focusedField: Field?
        var selection: NSRange?
        var observerQuestion = ""
        var references: [MiniBoxContextReference] = []

        func attach(_ reference: MiniBoxContextReference) {
            guard !isSuperseded, reference.itemID != key.itemID else { return }
            references.removeAll { $0.source == reference.source && $0.itemID == reference.itemID }
            references.insert(reference, at: 0)
            if references.count > 12 { references.removeLast() }
        }

        init(key: Key, interaction: TickerInteractionState?) {
            self.key = key
            guard let interaction else { return }
            inputText = interaction.response?.inputText ?? ""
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

        func stage(_ text: String, for item: TickerItem) {
            guard !isSuperseded, key == Key(item), let note = TickerStagedReply(item: item, text: text) else { return }
            preparedActionID = nil
            stagedObserverNote = note
            inputText = note.text
            hasUnconfirmedObserverDraft = true
            pendingInputActionID = nil
            commitFeedback = "Rascunho pronto. Revise e clique na ação desejada para enviar."
        }

        func prepare(_ reply: TickerDraftReply, for item: TickerItem) {
            guard !isSuperseded, item.streamID == nil, item.hasPendingInteraction, key == Key(item),
                  item.interaction?.actions.contains(where: { $0.id == reply.actionID }) == true else { return }
            preparedActionID = reply.actionID
            inputText = reply.note
            hasUnconfirmedObserverDraft = true
            pendingInputActionID = nil
            stagedObserverNote = nil
            commitFeedback = nil
        }

        /// Return never turns a note into an approval: "não publique" plus Enter must not press "Publicar".
        /// Only an action the user already chose, or a plain text submit, can leave from the keyboard.
        func keyboardAction(in actions: [TickerCardAction], command: Bool) -> TickerCardAction? {
            if let pendingInputActionID { return actions.first { $0.id == pendingInputActionID } }
            guard !hasUnconfirmedObserverDraft else { return nil }
            if actions.count == 1, actions[0].id == "submit" { return actions[0] }
            guard command, inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return actions.first { $0.style == .primary } ?? actions.first
        }

        func discard() {
            preparedActionID = nil
            inputText = ""
            hasUnconfirmedObserverDraft = false
            commitFeedback = nil
        }

        func toggleVoice(for item: TickerItem, using voice: TickerVoiceInputController) {
            guard !isSuperseded, item.streamID == nil, item.hasPendingInteraction, key == Key(item) else { return }
            guard !isDictating || dictation === voice else { return }
            dictation = voice
            refinementID = nil
            voice.onTranscript = { [weak self] text, final in
                if final { self?.prepareVoice(text, for: item) }
            }
            voice.toggleListening()
        }

        func prepareVoice(_ text: String, for item: TickerItem) {
            let instruction = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !instruction.isEmpty, let actions = item.interaction?.actions,
                  let fallback = TickerReplyDrafter.deterministicDraftReply(actions: actions, instruction: instruction) else { return }
            prepare(fallback, for: item)
            guard preparedActionID != nil, !TickerInteractionRuntime.isRunningTests else { return }
            let id = UUID()
            refinementID = id
            Task { [weak self] in
                guard let reply = await TickerReplyDrafter.draftReply(for: item, instruction: instruction),
                      let self, refinementID == id else { return }
                // Never swap the target under a pointer or replace an edit.
                if reply.actionID == preparedActionID && !reply.note.isEmpty {
                    prepare(reply, for: item)
                }
            }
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
        let draft = Draft(key: key, interaction: item.interaction)
        // A frozen host must never replace another host's current draft.
        if let store, !store.items.contains(where: { $0.id == item.id && Key($0) == key }) {
            draft.supersede()
            return draft
        }
        drafts[item.id]?.supersede()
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
            if !draft.isSuperseded && draft.key != Key(current) { draft.supersede() }
        }
    }

    func commit(_ draft: Draft, actionID: String, explicitClick: Bool, store: TickerStore) -> TickerCommitResult? {
        guard !draft.isSuperseded, let id = draft.key.interactionID, let current = store.item(interactionID: id),
              current.streamID == nil, current.hasPendingInteraction, !current.isExpired(),
              draft.key == Key(current), drafts[current.id] === draft,
              let action = current.interaction?.actions.first(where: { $0.id == actionID }) else {
            draft.commitFeedback = "A solicitação mudou ou foi encerrada. Abra novamente para revisar."
            return nil
        }
        guard !draft.isDictating, draft.preparedActionID == nil || draft.preparedActionID == actionID,
              explicitClick || !draft.hasUnconfirmedObserverDraft else {
            draft.commitFeedback = "Escolha um botão de ação para confirmar o envio."
            return nil
        }
        let note = draft.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = draft.formValues.sorted { $0.key < $1.key }
            .map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        let input = note.isEmpty ? fallback : note
        guard !action.requiresInput || input != nil else {
            draft.pendingInputActionID = actionID
            draft.commitFeedback = "Digite uma nota para enviar."
            return nil
        }
        let result = TickerResponseBroker.shared.commitResponse(
            interactionID: id, actionID: actionID, inputText: input, formValues: draft.formValues,
            checkedIDs: draft.checkedIDs.mapValues { $0.sorted() }, selectedChoices: draft.selectedChoices, store: store
        )
        if case .committed = result {
            draft.preparedActionID = nil
            draft.hasUnconfirmedObserverDraft = false
            draft.stagedObserverNote = nil
            draft.focusedField = nil
        }
        return result
    }
}
