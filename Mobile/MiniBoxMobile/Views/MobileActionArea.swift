import SwiftUI

// The decision's choices under the thumb (rules in `Core/MobileActionLayout.swift`):
// one full-width primary, the other choices side by side or stacked, "Mais" for the rest,
// and "Comentar" as a quiet field that opens a reply sheet. Choosing only opens the review:
// the hold, proof and Face ID gates still apply there.

extension MobileActionLayout.TextSize {
    init(_ size: DynamicTypeSize) {
        switch size {
        case .xSmall: self = .xSmall
        case .small: self = .small
        case .medium: self = .medium
        case .large: self = .large
        case .xLarge: self = .xLarge
        case .xxLarge: self = .xxLarge
        case .xxxLarge: self = .xxxLarge
        case .accessibility1: self = .accessibility1
        case .accessibility2: self = .accessibility2
        case .accessibility3: self = .accessibility3
        case .accessibility4: self = .accessibility4
        case .accessibility5: self = .accessibility5
        @unknown default: self = .large
        }
    }
}

/// One reply about to be written: the card and the free-text action it answers with.
struct MobileCommentTarget: Identifiable, Equatable {
    let card: MobileRadarCard
    let action: MobileRadarAction
    var id: String { "\(card.id)|\(action.id)" }
}

struct MobileDecisionActionArea: View {
    let card: MobileRadarCard
    /// Opens the review of one choice (nothing is sent).
    let choose: (MobileRadarAction) -> Void
    /// Opens the reply sheet.
    let comment: (MobileRadarAction) -> Void

    /// The largest text the band takes: past it the page above scrolls, the band stays readable.
    static let maxTextSize = DynamicTypeSize.accessibility3

    @Environment(\.dynamicTypeSize) private var type
    @State private var width: CGFloat = 0

    var body: some View {
        let layout = MobileActionLayout.make(actions: card.actions, width: Double(width),
                                             textSize: .init(min(type, Self.maxTextSize)))
        VStack(spacing: Veto.Spacing.sm) {
            if let primary = layout.primary {
                choiceButton(primary, primary: true)
            }
            if !layout.inline.isEmpty || layout.showsMore {
                switch layout.axis {
                case .row:
                    // The estimate chose a row; if the real text is wider after all, stack rather than cut a word.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Veto.Spacing.sm) { others(layout, oneLine: true) }
                        VStack(spacing: Veto.Spacing.sm) { others(layout, oneLine: false) }
                    }
                case .grid:
                    grid(layout)
                case .stack:
                    VStack(spacing: Veto.Spacing.sm) { others(layout, oneLine: false) }
                }
            }
            if let action = layout.comment {
                MobileCommentField(action: action, source: card.source) { comment(action) }
            }
        }
        .dynamicTypeSize(...Self.maxTextSize)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// Two equal columns; an odd last choice takes the full width. The estimate is cautious, so a single row is
    /// tried first with the real text; a stack is the last resort when a label does not fit half the width.
    private func grid(_ layout: MobileActionLayout) -> some View {
        let pairs = stride(from: 0, to: layout.inline.count, by: 2).map { Array(layout.inline[$0..<min($0 + 2, layout.inline.count)]) }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Veto.Spacing.sm) { others(layout, oneLine: true) }
            VStack(spacing: Veto.Spacing.sm) {
                ForEach(pairs, id: \.first?.id) { pair in
                    HStack(spacing: Veto.Spacing.sm) {
                        ForEach(pair) { choiceButton($0, primary: false, oneLine: true) }
                    }
                }
            }
            VStack(spacing: Veto.Spacing.sm) { others(layout, oneLine: false) }
        }
    }

    @ViewBuilder private func others(_ layout: MobileActionLayout, oneLine: Bool) -> some View {
        ForEach(layout.inline) { choiceButton($0, primary: false, oneLine: oneLine) }
        if layout.showsMore { more(layout) }
    }

    private func choiceButton(_ action: MobileRadarAction, primary: Bool, oneLine: Bool = false) -> some View {
        Button {
            if action.requiresInput { comment(action) } else { choose(action) }
        } label: {
            Text(action.label)
                .lineLimit(oneLine ? 1 : 3)
                .fixedSize(horizontal: oneLine, vertical: !oneLine)
        }
        .buttonStyle(VetoButtonStyle(primary: primary && action.role != .destructive, tall: primary,
                                     tone: action.role == .destructive ? .destructive : nil))
        .accessibilityLabel(action.label)
        .accessibilityHint(action.requiresInput ? "Abre uma folha para escrever a resposta"
                                                : "Abre a revisão antes de confirmar")
    }

    private func more(_ layout: MobileActionLayout) -> some View {
        Menu {
            ForEach(layout.overflow) { action in
                Button(action.label) {
                    if action.requiresInput { comment(action) } else { choose(action) }
                }
            }
        } label: {
            Text(layout.moreLabel)
                .lineLimit(1)
                .font(.headline)
            .foregroundStyle(Veto.ink)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Capsule().fill(Veto.ActionRole.secondary.surface))
            .overlay(Capsule().strokeBorder(Veto.hairline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .accessibilityLabel("Mais \(layout.overflow.count) opções")
        .accessibilityHint(layout.overflow.map(\.label).joined(separator: ", "))
    }
}

/// "Comentar": looks like a calm, empty text field. Tapping it opens the reply sheet with the keyboard up.
struct MobileCommentField: View {
    let action: MobileRadarAction
    let source: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Text(Self.placeholder(for: action))
                .foregroundStyle(Veto.mist)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.body)
            .padding(.horizontal, Veto.Spacing.md)
            .padding(.vertical, Veto.Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: Veto.Radius.lg, style: .continuous).fill(Veto.inset))
            .overlay(RoundedRectangle(cornerRadius: Veto.Radius.lg, style: .continuous)
                .strokeBorder(Veto.insetHairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.label)
        .accessibilityHint("Abre uma folha para escrever a resposta para \(source)")
    }

    /// "Comentar…" for the usual label, the agent's own words otherwise.
    static func placeholder(for action: MobileRadarAction) -> String {
        action.id == "need_more_context" ? "Comentar…" : "\(action.label)…"
    }
}

// MARK: - Reply sheet

/// A keyboard-first reply: the card in one line, a growing text field focused at once, Enviar above the keyboard.
/// Enviar uses the same signed path as every answer (Face ID, and the hold for high-impact actions).
struct MobileCommentComposer: View {
    let card: MobileRadarCard
    let action: MobileRadarAction
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var frozenRevision: String?

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Veto.Spacing.md) {
                    VStack(alignment: .leading, spacing: Veto.Spacing.xxs) {
                        Text(card.source).font(.footnote.weight(.semibold)).foregroundStyle(Veto.mist)
                        Text(card.title).font(.subheadline).foregroundStyle(Veto.pearl)
                            .lineLimit(type.isAccessibilitySize ? 2 : 3)
                    }
                    .accessibilityElement(children: .combine)
                    TextField("Escreva sua resposta", text: $text,
                              prompt: Text("Escreva sua resposta").foregroundColor(Veto.mist), axis: .vertical)
                        .lineLimit(type.isAccessibilitySize ? 3...8 : 4...10)
                        .font(.body)
                        .foregroundStyle(Veto.ink)
                        .focused($focused)
                        .padding(Veto.Spacing.md)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: Veto.Radius.lg, style: .continuous).fill(Veto.inset))
                        .overlay(RoundedRectangle(cornerRadius: Veto.Radius.lg, style: .continuous)
                            .strokeBorder(focused ? Veto.mint.opacity(0.6) : Veto.insetHairline, lineWidth: 1))
                        .accessibilityLabel("Sua resposta para \(card.source)")
                    // One quiet line under the field: why Enviar is off (if it is), and Ocultar teclado while typing.
                    // Side by side when they fit, one under the other at large text.
                    if focused || blockedReason != nil {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: Veto.Spacing.md) {
                                reasonText.fixedSize(horizontal: false, vertical: true)
                                hideKeyboard
                            }
                            VStack(alignment: .leading, spacing: Veto.Spacing.xs) {
                                reasonText
                                hideKeyboard
                            }
                        }
                    }
                }
                .padding(Veto.Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MobileBiometricHoldButton(
                    title: "Enviar", systemImage: nil, role: .primaryMint,
                    revision: card.revision, requiresHold: action.requiresHold,
                    isEnabled: blockedReason == nil && !trimmed.isEmpty,
                    summary: "\(action.label) · \(card.source)\n\(trimmed)",
                    onConfirmed: {
                        guard let frozenRevision else { return .refused("O item mudou. Abra de novo.") }
                        let outcome = await store.submit(card: card, frozenRevision: frozenRevision, action: action,
                                                         inputText: trimmed)
                        if case .receipt(let phase) = outcome, phase != .failed {
                            try? await Task.sleep(for: .milliseconds(600))
                            dismiss()
                        }
                        return outcome
                    }
                )
                .padding(.horizontal, Veto.Spacing.lg)
                .padding(.top, Veto.Spacing.sm)
                .padding(.bottom, Veto.Spacing.sm)
                // Opaque: the scrolled text must never show through behind Enviar.
                .background(Color(hex: Veto.Glass.bandHex).ignoresSafeArea(edges: .bottom))
            }
            .background(VetoStage())
            .navigationTitle(action.id == "need_more_context" ? "Comentar" : action.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            }
        }
        .tint(.white)
        // Past AX2 the field, Enviar and the keyboard no longer fit together on a phone.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .presentationDetents(type.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Veto.Radius.stage)
        .presentationBackground { VetoStage() }
        .task(id: card.id) {
            frozenRevision = card.revision
            focused = true
            await store.loadEvidence(for: card)
        }
    }

    @ViewBuilder private var reasonText: some View {
        if let reason = blockedReason {
            Text(reason).font(.footnote).foregroundStyle(Veto.amber)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var hideKeyboard: some View {
        if focused {
            Button("Ocultar teclado") { focused = false }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Veto.ink)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    /// Why Enviar is off, in words. Empty text needs no sentence: the field says it.
    private var blockedReason: String? {
        if frozenRevision != nil, frozenRevision != card.revision { return "O item mudou no Mac. Feche e abra de novo." }
        if !card.isAnswerable(at: .now) { return "Esta rodada não aceita mais respostas." }
        if !store.canDecide { return store.decisionUnavailableReason }
        if action.requiresEvidence, store.evidence[card.id]?.revision != card.revision {
            return "Prova ausente ou desatualizada: envio bloqueado."
        }
        return nil
    }
}

// MARK: - "Arquivar sem decidir?"

/// The one confirmation shown before an answerable round is archived, wherever Arquivar was pressed.
struct MobileArchiveConfirmation: ViewModifier {
    /// Called after "Arquivar mesmo assim"; archives with `confirmed: true`.
    let confirm: (MobileRadarCard) -> Void
    @Environment(MobileRadarStore.self) private var store

    func body(content: Content) -> some View {
        // An alert, not a confirmation dialog: on iOS 26 the dialog hides its cancel button,
        // and "Voltar e decidir" must stay visible beside the destructive choice.
        content.alert(
            MobileThumbActions.confirmTitle,
            isPresented: Binding(get: { store.archiveConfirmation != nil },
                                 set: { if !$0 { store.archiveConfirmation = nil } }),
            presenting: store.archiveConfirmation
        ) { card in
            Button("Arquivar mesmo assim", role: .destructive) { confirm(card) }
            Button("Voltar e decidir", role: .cancel) { store.archiveConfirmation = nil }
        } message: { card in
            Text(MobileThumbActions.confirmMessage(for: card))
        }
    }
}

// MARK: - Question status in words

/// "Expirou" / "Sem opções para escolher": why a card that looked like a decision now only offers Arquivar.
struct MobileQuestionStatus: View {
    let card: MobileRadarCard

    var body: some View {
        let question = card.question(at: .now)
        if question == .expired || question == .noOptions, let label = question.label {
            Text(question == .expired ? "\(label) · nada para decidir" : label)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Veto.mist)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(question == .expired ? "Decisão expirada. Pode arquivar." : "\(label). Pode arquivar.")
        }
    }
}
