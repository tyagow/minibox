import SwiftUI

// Decision input on the phone (plan §1 Z2, §4 "One decision, one round, one result").
// - No swipe, voice command, notification, AI suggestion or shortcut can commit.
// - High-impact actions: explicit review, then a continuous 850 ms hold, then fresh Face ID.
// - Every phone answer is Secure Enclave–signed; the hold is the extra gate for high impact.
// - VoiceOver gets a separately focused confirmation screen followed by the same biometric gate.

// MARK: - Receipt track

struct MobileReceiptTrack: View {
    let phase: MobileReceiptPhase

    var body: some View {
        HStack(spacing: MobileObsidian.Spacing.xs) {
            switch phase {
            case .failed, .unknown:
                Label(phase.label, systemImage: phase == .failed ? "xmark.octagon.fill" : "questionmark.circle.fill")
                    .foregroundStyle(phase == .failed ? MobileObsidian.coral : MobileObsidian.amber)
            default:
                let reached = MobileReceiptPhase.track.firstIndex(of: phase) ?? 0
                ForEach(Array(MobileReceiptPhase.track.enumerated()), id: \.offset) { index, step in
                    if index > 0 {
                        Rectangle()
                            .fill(index <= reached ? MobileObsidian.emerald : MobileObsidian.divider)
                            .frame(width: 14, height: 2)
                    }
                    Label(step.label, systemImage: index <= reached ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(index <= reached ? MobileObsidian.emerald : MobileObsidian.muted)
                }
            }
        }
        .font(.caption.weight(.semibold))
        .labelStyle(.titleAndIcon)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Recibo: \(phase.label)")
    }
}

// MARK: - Hold-to-confirm + biometric bar

struct MobileBiometricHoldButton: View {
    let title: String
    let systemImage: String
    let role: MobileObsidian.ActionRole
    let revision: String
    let requiresHold: Bool
    let isEnabled: Bool
    let summary: String
    let onConfirmed: @MainActor () async -> MobileRadarStore.SubmitOutcome

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var gate: MobileHoldGate
    @State private var progress: Double = 0
    @State private var touchActive = false
    @State private var ticker: Task<Void, Never>?
    @State private var busy = false
    @State private var outcome: MobileRadarStore.SubmitOutcome?
    @State private var showAccessibleConfirm = false
    @State private var armedPulse = 0
    @State private var size: CGSize = .zero

    init(title: String, systemImage: String = "faceid", role: MobileObsidian.ActionRole = .primaryMint,
         revision: String, requiresHold: Bool, isEnabled: Bool, summary: String,
         onConfirmed: @escaping @MainActor () async -> MobileRadarStore.SubmitOutcome) {
        self.title = title
        self.systemImage = systemImage
        self.role = role
        self.revision = revision
        self.requiresHold = requiresHold
        self.isEnabled = isEnabled
        self.summary = summary
        self.onConfirmed = onConfirmed
        _gate = State(initialValue: MobileHoldGate(revision: revision))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.xs) {
            if voiceOver || !requiresHold {
                tapButton
            } else {
                holdBar
            }
            switch outcome {
            case .receipt(let phase)?: MobileReceiptTrack(phase: phase)
            case .refused(let reason)?:
                Text(reason).font(.footnote).foregroundStyle(MobileObsidian.amber)
            case nil: EmptyView()
            }
        }
        .onChange(of: revision) { _, newRevision in
            gate.observe(revision: newRevision)
            stopTicker()
            progress = 0
            gate = MobileHoldGate(revision: newRevision)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { cancel(.backgrounded) }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: armedPulse)
        .sensoryFeedback(trigger: outcome) { _, result in
            switch result {
            case .receipt(.failed), .refused: .error
            case .receipt(.unknown): .warning
            case .receipt: .success
            case nil: nil
            }
        }
        .confirmationDialog(title, isPresented: $showAccessibleConfirm, titleVisibility: .visible) {
            Button("Confirmar com biometria") { Task { await confirm() } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(summary)
        }
    }

    /// Normal-impact path (and the VoiceOver path): one tap opens review, Face ID signs.
    private var tapButton: some View {
        Button {
            if requiresHold || voiceOver {
                showAccessibleConfirm = true
            } else {
                Task { await confirm() }
            }
        } label: {
            HStack {
                if busy { ProgressView().tint(role.ink) } else { Image(systemName: systemImage) }
                Text(requiresHold ? "\(title)…" : title)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(DuskButtonStyle(primary: role == .primaryMint || role == .primary))
        .disabled(!isEnabled || busy)
        .accessibilityHint(requiresHold ? "Abre uma confirmação separada e depois pede a biometria" : "Pede a biometria e envia uma vez")
    }

    /// High-impact path: continuous 850 ms hold with a progress fill, then Face ID.
    private var holdBar: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: MobileObsidian.Radius.sm, style: .continuous)
                .fill(MobileObsidian.ActionRole.secondary.surface)
            GeometryReader { proxy in
                RoundedRectangle(cornerRadius: MobileObsidian.Radius.sm, style: .continuous)
                    .fill(role.surface)
                    .frame(width: proxy.size.width * progress)
                    .animation(reduceMotion ? nil : .linear(duration: 0.016), value: progress)
            }
            // The label is drawn twice: light ink over the empty track, the role's own ink clipped to
            // the filled part, so every glyph keeps its measured contrast while the fill passes under it.
            holdLabel.foregroundStyle(MobileObsidian.ink)
            holdLabel.foregroundStyle(role.ink)
                .mask(alignment: .leading) {
                    Rectangle().frame(width: size.width * progress)
                }
                .accessibilityHidden(true)
        }
        .frame(minHeight: 56)
        .overlay(RoundedRectangle(cornerRadius: MobileObsidian.Radius.sm, style: .continuous)
            .strokeBorder(role.border == .clear ? MobileObsidian.hairline : role.border, lineWidth: 1))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .contentShape(Rectangle())
        .opacity(isEnabled ? 1 : 0.5)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard isEnabled, !busy else { return }
                    if !touchActive {
                        touchActive = true
                        begin()
                    }
                    let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -12, dy: -12)
                    if !bounds.contains(value.location) { cancel(.draggedOff) }
                }
                .onEnded { _ in
                    touchActive = false
                    if gate.phase != .armed { cancel(.fingerLifted) }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint("Segure por quase um segundo. Depois a biometria confirma.")
        .accessibilityAction(named: "Confirmar \(title)") { showAccessibleConfirm = true }
    }

    private var holdLabel: some View {
        HStack(spacing: MobileObsidian.Spacing.sm) {
            if busy {
                ProgressView().tint(MobileObsidian.ink)
            } else {
                Image(systemName: progress > 0 ? systemImage : "hand.tap")
            }
            Text(busy ? "Confirmando…" : progress > 0 ? "Continue segurando" : "Segure para \(title.lowercased())")
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, MobileObsidian.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func begin() {
        gate.begin(at: ProcessInfo.processInfo.systemUptime)
        outcome = nil
        stopTicker()
        ticker = Task { @MainActor in
            while !Task.isCancelled {
                progress = gate.tick(at: ProcessInfo.processInfo.systemUptime)
                if gate.phase == .armed {
                    armedPulse += 1
                    await confirm()
                    return
                }
                guard case .holding = gate.phase else { return }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func cancel(_ reason: MobileHoldCancelReason) {
        guard !busy else { return }
        gate.cancel(reason)
        stopTicker()
        progress = 0
    }

    private func stopTicker() {
        ticker?.cancel()
        ticker = nil
    }

    private func confirm() async {
        guard isEnabled, !busy else { return }
        busy = true
        outcome = await onConfirmed()
        busy = false
        gate.reset()
        progress = 0
    }
}

// MARK: - Decision Sheet (Uma por vez + Lista)

struct MobileDecisionSheetSection: View {
    let card: MobileRadarCard
    let sheet: MobileDecisionSheet
    @Environment(MobileRadarStore.self) private var store

    enum Mode: String, CaseIterable, Identifiable {
        case one = "Uma por vez"
        case list = "Lista"
        var id: String { rawValue }
    }

    @AppStorage("minibox.mobile.decision-sheet.mode") private var modeRaw = Mode.one.rawValue
    @State private var choices: [String: MobileDecisionChoice] = [:]
    @State private var index = 0
    @State private var frozenRevision: String?
    @State private var restored = false
    @State private var draftWarning: String?

    private var mode: Mode { Mode(rawValue: modeRaw) ?? .one }

    private var submitAction: MobileRadarAction? {
        card.actions.first { $0.role == .primary } ?? card.actions.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.md) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: MobileObsidian.Spacing.xxs) {
                    Text(sheet.title).font(.headline).foregroundStyle(MobileObsidian.ink)
                    if let summary = sheet.summary {
                        Text(summary).font(.subheadline).foregroundStyle(MobileObsidian.muted)
                    }
                }
                Spacer()
            }
            Picker("Modo", selection: $modeRaw) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)

            if mode == .one {
                oneAtATime
            } else {
                VStack(spacing: MobileObsidian.Spacing.md) {
                    ForEach(sheet.items) { item in
                        MobileDecisionItemCard(item: item, choice: binding(for: item))
                    }
                }
            }

            if card.revision != frozenRevision, frozenRevision != nil {
                HStack {
                    Label("O item mudou desde que você abriu.", systemImage: "arrow.triangle.2.circlepath")
                        .foregroundStyle(MobileObsidian.amber)
                    Spacer()
                    Button("Revisar de novo") { frozenRevision = card.revision }
                        .buttonStyle(MobileActionButtonStyle(.warning))
                }
                .font(.subheadline)
            }

            submitBar
            if let draftWarning {
                Text(draftWarning).font(.footnote).foregroundStyle(MobileObsidian.amber)
            }
        }
        .task(id: card.id) { await restore() }
        .onChange(of: choices) { _, newChoices in
            guard restored, let key = store.draftKey(for: card) else { return }
            let draft = MobileDraft(key: key, savedAt: .now, choices: newChoices)
            Task { draftWarning = await store.saveDraft(draft) }
        }
    }

    // MARK: One at a time

    private var oneAtATime: some View {
        VStack(spacing: MobileObsidian.Spacing.sm) {
            if sheet.items.indices.contains(index) {
                MobileDecisionItemCard(item: sheet.items[index], choice: binding(for: sheet.items[index]))
                    .id(sheet.items[index].id)
            }
            HStack(spacing: 0) {
                Button { index = max(index - 1, 0) } label: {
                    Image(systemName: "chevron.left").frame(width: MobileObsidian.minTouch, height: MobileObsidian.minTouch)
                }
                .disabled(index == 0)
                .accessibilityLabel("Decisão anterior")
                Spacer(minLength: 0)
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(Array(sheet.items.enumerated()), id: \.element.id) { position, item in
                            Button { index = position } label: {
                                dot(answered: choices[item.id] != nil, current: position == index, high: item.isHighStakes)
                                    .frame(width: MobileObsidian.minTouch, height: MobileObsidian.minTouch)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Decisão \(position + 1)" + (choices[item.id] != nil ? ", respondida" : ", sem resposta"))
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.center)
                Spacer(minLength: 0)
                Button { index = min(index + 1, sheet.items.count - 1) } label: {
                    Image(systemName: "chevron.right").frame(width: MobileObsidian.minTouch, height: MobileObsidian.minTouch)
                }
                .disabled(index >= sheet.items.count - 1)
                .accessibilityLabel("Próxima decisão")
            }
            .foregroundStyle(MobileObsidian.ink)
        }
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: index = min(index + 1, sheet.items.count - 1)
            case .decrement: index = max(index - 1, 0)
            @unknown default: break
            }
        }
    }

    private func dot(answered: Bool, current: Bool, high: Bool) -> some View {
        ZStack {
            Circle()
                .fill(answered ? MobileObsidian.emerald : Color.clear)
                .overlay(Circle().strokeBorder(high && !answered ? MobileObsidian.amber : MobileObsidian.muted, lineWidth: 1.5))
                .frame(width: 10, height: 10)
            if current {
                Circle().strokeBorder(MobileObsidian.ink, lineWidth: 2).frame(width: 18, height: 18)
            }
        }
    }

    // MARK: Submit

    private var submitBar: some View {
        let complete = MobileDecisionSelection.isComplete(choices, for: sheet)
        let missing = MobileDecisionSelection.unansweredCount(choices, for: sheet)
        let action = submitAction
        let requiresHold = MobileDecisionSelection.requiresHold(choices, for: sheet) || (action?.requiresHold ?? false)
        let fresh = frozenRevision == card.revision
        let enabled = complete && fresh && store.canDecide && action != nil
        return VStack(alignment: .leading, spacing: MobileObsidian.Spacing.xs) {
            if !complete {
                Text(missing > 0 ? "Faltam \(missing) resposta(s). Itens de alto impacto nunca vêm marcados."
                                 : "Escreva a nota de cada “Mudar…”.")
                    .font(.footnote)
                    .foregroundStyle(MobileObsidian.muted)
            } else if action == nil {
                Text("O Mac não liberou envio para este card.").font(.footnote).foregroundStyle(MobileObsidian.muted)
            } else if !store.canDecide {
                Text(store.decisionUnavailableReason)
                    .font(.footnote)
                    .foregroundStyle(Dusk.secondary)
            }
            MobileBiometricHoldButton(
                title: "Enviar \(sheet.items.count) respostas",
                revision: card.revision,
                requiresHold: requiresHold,
                isEnabled: enabled,
                summary: summaryText(),
                onConfirmed: {
                    guard let action, let frozenRevision else { return .refused("Ação indisponível.") }
                    return await store.submit(card: card, frozenRevision: frozenRevision, action: action,
                                              decisionChoices: choices)
                }
            )
        }
    }

    private func summaryText() -> String {
        sheet.items.map { item in
            let answer: String
            switch choices[item.id] {
            case .accept?: answer = item.acceptLabel
            case .opposite?: answer = item.oppositeLabel
            case .change(let note)?: answer = "Mudar: \(note)"
            case nil: answer = "sem resposta"
            }
            return "\(item.id) · \(answer)"
        }.joined(separator: "\n")
    }

    private func binding(for item: MobileDecisionItem) -> Binding<MobileDecisionChoice?> {
        Binding(get: { choices[item.id] }, set: { choices[item.id] = $0 })
    }

    private func restore() async {
        frozenRevision = card.revision
        if let draft = await store.loadDraft(for: card), draft.key.revision == card.revision {
            // A draft is restored for review only; it never sends itself.
            choices = draft.choices
        } else {
            choices = MobileDecisionSelection.initialChoices(for: sheet)
        }
        index = sheet.items.firstIndex { choices[$0.id] == nil } ?? 0
        restored = true
    }
}

/// One decision: recommendation, consequences, evidence and three explicit answers.
struct MobileDecisionItemCard: View {
    let item: MobileDecisionItem
    @Binding var choice: MobileDecisionChoice?
    @State private var editingNote = false
    @State private var note = ""
    @FocusState private var noteFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: MobileObsidian.Spacing.xs) {
                Text(item.id).font(.caption.weight(.bold).monospaced()).foregroundStyle(MobileObsidian.muted)
                if item.isHighStakes {
                    MobilePill("Alto impacto · escolha explícita", systemImage: "exclamationmark.shield", role: .warning)
                }
            }
            Text(item.title).font(.headline).foregroundStyle(MobileObsidian.ink)
            Text("Recomendação: \(item.recommendation)").font(.subheadline).foregroundStyle(MobileObsidian.ink)
            if let meaning = item.meaning {
                Text(meaning).font(.subheadline).foregroundStyle(MobileObsidian.muted)
            }
            if let ifAccept = item.ifAccept {
                consequence("Se aceitar", ifAccept, color: MobileObsidian.emerald)
            }
            if let ifOpposite = item.ifOpposite {
                consequence("Se oposto", ifOpposite, color: MobileObsidian.coral)
            }
            if !item.evidence.isEmpty {
                VStack(alignment: .leading, spacing: MobileObsidian.Spacing.xxs) {
                    ForEach(Array(item.evidence.enumerated()), id: \.offset) { _, line in
                        Label(line, systemImage: "doc.text.magnifyingglass")
                            .font(.footnote)
                            .foregroundStyle(MobileObsidian.muted)
                    }
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: MobileObsidian.Spacing.xs) { answerButtons }
                VStack(spacing: MobileObsidian.Spacing.xs) { answerButtons }
            }
            if editingNote || choice?.note != nil {
                TextField("O que mudar?", text: $note, axis: .vertical)
                    .lineLimit(2...5)
                    .focused($noteFocused)
                    .padding(MobileObsidian.Spacing.sm)
                    .frame(minHeight: MobileObsidian.minTouch)
                    .duskGlass()
                    .foregroundStyle(MobileObsidian.ink)
                    .onChange(of: note) { _, text in choice = .change(note: text) }
                    .submitLabel(.done)
            }
        }
        .padding(MobileObsidian.Spacing.md)
        .mobileCardSurface()
        .onAppear { note = choice?.note ?? "" }
    }

    @ViewBuilder private var answerButtons: some View {
        answer(item.acceptLabel, systemImage: "checkmark", selected: choice == .accept) {
            editingNote = false
            choice = .accept
        }
        answer(item.oppositeLabel, systemImage: "arrow.uturn.left", selected: choice == .opposite) {
            editingNote = false
            choice = .opposite
        }
        answer("Mudar…", systemImage: "pencil", selected: choice?.note != nil) {
            editingNote = true
            choice = .change(note: note)
            noteFocused = true
        }
    }

    private func answer(_ title: String, systemImage: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: selected ? "checkmark.circle.fill" : systemImage)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(MobileActionButtonStyle(selected ? .positive : .secondary, fillWidth: true))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func consequence(_ title: String, _ text: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MobileObsidian.Spacing.xs) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(color)
            Text(text).font(.subheadline).foregroundStyle(MobileObsidian.ink)
        }
    }
}

// MARK: - Single-round action panel

/// Actions for a non-sheet card: every action comes from the Hub snapshot, never invented here.
struct MobileDecisionPanel: View {
    @FocusState private var writing: Bool
    var choice: MobileRadarAction? = nil
    private var actions: [MobileRadarAction] { card.actions.filter { choice == nil || $0 == choice } }
    let card: MobileRadarCard
    @Environment(MobileRadarStore.self) private var store
    @State private var inputText = ""
    @State private var frozenRevision: String?

    var body: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.sm) {
            if actions.contains(where: \.requiresInput) {
                HStack(alignment: .bottom, spacing: 0) {
                    TextField("Resposta", text: $inputText, prompt: Text("Resposta").foregroundColor(Dusk.secondary), axis: .vertical)
                        .accessibilityLabel("Sua resposta para \(card.source)")
                        .focused($writing)
                        .onAppear { writing = true }
                        .lineLimit(1...4)
                        .padding(MobileObsidian.Spacing.sm)
                        .frame(minHeight: MobileObsidian.minTouch)
                    if writing {
                        Button { writing = false } label: {
                            Image(systemName: "keyboard.chevron.compact.down")
                                .font(.system(size: 19))
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Ocultar teclado")
                    }
                }
                .duskGlass()
                .foregroundStyle(MobileObsidian.ink)
            }
            if !store.canDecide {
                Text(store.decisionUnavailableReason)
                    .font(.footnote)
                    .foregroundStyle(Dusk.secondary)
            }
            ForEach(actions) { action in
                let needsText = action.requiresInput && inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let proofMissing = action.requiresEvidence && store.evidence[card.id]?.revision != card.revision
                MobileBiometricHoldButton(
                    title: action.label,
                    systemImage: action.requiresHold ? "faceid" : "paperplane",
                    role: Self.role(for: action),
                    revision: card.revision,
                    requiresHold: action.requiresHold,
                    isEnabled: store.canDecide && !needsText && !proofMissing && frozenRevision == card.revision,
                    summary: "\(action.label) · \(card.source)\n\(card.title)",
                    onConfirmed: {
                        guard let frozenRevision else { return .refused("Revise a prova primeiro.") }
                        return await store.submit(card: card, frozenRevision: frozenRevision, action: action,
                                                  inputText: action.requiresInput ? inputText : nil)
                    }
                )
                if proofMissing {
                    Text("Prova ausente ou desatualizada: ação bloqueada.").font(.footnote).foregroundStyle(MobileObsidian.amber)
                }
            }
            if let receipt = store.receipts[card.id] {
                MobileReceiptTrack(phase: receipt)
            }
        }
        .task(id: card.id) { frozenRevision = card.revision }
    }

    static func role(for action: MobileRadarAction) -> MobileObsidian.ActionRole {
        switch action.role {
        case .primary: action.requiresHold ? .primary : .primaryMint
        case .secondary: .secondary
        case .destructive: action.requiresHold ? .destructiveSolid : .destructive
        }
    }
}

/// An inline choice only opens review. The same hold, proof and signature gates apply.
struct MobileReviewButtons: View {
    let card: MobileRadarCard
    var compact = false
    let review: (MobileRadarAction?) -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let grid = !compact && type < .xxLarge && (3...4).contains(card.actions.count)
            && card.actions.allSatisfy { $0.label.count <= 12 }
        if card.decisionSheet != nil || card.visualMock != nil || card.actions.isEmpty
            || (!grid && card.actions.count > 2) || card.actions.contains(where: { $0.label.count > 24 }) {
            Button("Revisar") { review(nil) }
                .buttonStyle(DuskButtonStyle(primary: true, compact: compact))
        } else if grid {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) { choices }
        } else if compact || type.isAccessibilitySize {
            VStack(spacing: compact ? 0 : 6) { choices }
        } else {
            HStack(spacing: 10) { choices }
        }
    }

    private var choices: some View {
        ForEach(card.actions) { action in
            Button(action.label) { review(action) }
                .buttonStyle(DuskButtonStyle(primary: action.role == .primary, compact: compact))
                .accessibilityHint("Abre a revisão antes de confirmar")
        }
    }
}

private extension MobileRadarStore {
    var decisionUnavailableReason: String {
        if case .offline = connection { return "Sem conexão com o Mac. Só leitura." }
        if !writesEnabled { return "Aguardando atualização do Mac. Só leitura." }
        if !biometry.canSign { return MobileBiometryStatus.readOnlyMessage }
        return "Este iPhone não tem permissão para responder."
    }
}
