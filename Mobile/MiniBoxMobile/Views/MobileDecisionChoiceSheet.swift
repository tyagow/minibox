import SwiftUI

// A · Manchete, decision state: the choice rises to the thumb as a short sheet over the dimmed card.
// "Sua decisão", the choice, what happens and what if it goes wrong, then the same gated panel as before
// (hold, proof check, biometric signature). The other choices switch the panel; none of them sends anything.

struct MobileDecisionChoiceSheet: View {
    let card: MobileRadarCard
    @State private var selected: MobileRadarAction?
    @State private var height: CGFloat = 420
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type

    init(card: MobileRadarCard, choice: MobileRadarAction?) {
        self.card = card
        _selected = State(initialValue: choice ?? (card.actions.count == 1 ? card.actions.first : nil))
    }

    var body: some View {
        let reading = MobileCardReading(card: card, evidence: store.evidence[card.id])
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Sua decisão", systemImage: "hand.raised.fill")
                        .font(.footnote.weight(.bold)).foregroundStyle(Veto.coral)
                        .padding(.horizontal, 11).padding(.vertical, 5)
                        .background(Veto.coral.opacity(0.16), in: Capsule())
                    Spacer(minLength: 0)
                    Button { dismiss() } label: { MobileCircleIcon(name: "xmark") }
                        .accessibilityLabel("Fechar")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(selected?.label ?? "Escolha uma resposta")
                        .font(.system(size: 28, weight: .heavy)).accessibilityAddTraits(.isHeader)
                    Text(reading.headline).font(.subheadline).foregroundStyle(Veto.pearl)
                }
                consequences(reading)
                if let selected {
                    MobileDecisionPanel(choice: selected, card: card)
                        .id(selected.id)
                } else {
                    choiceList
                }
                if selected?.requiresHold == true {
                    Text("\(store.biometry.canSign ? store.biometry.label : "A biometria") assina no iPhone. Soltar cancela.")
                        .font(.footnote).foregroundStyle(Veto.mist)
                        .frame(maxWidth: .infinity)
                }
                // Two choices (the mock's "Publicar" / "Esperar"): the other one switches the panel.
                // With more choices the sheet stays on the one picked; close it to pick another.
                if let selected, card.actions.count == 2 {
                    ForEach(card.actions.filter { $0 != selected }) { other in
                        Button(other.label) { withAnimation(Veto.Motion.settle) { self.selected = other } }
                            .buttonStyle(VetoButtonStyle(tall: true))
                            .accessibilityHint("Troca a escolha. Nada é enviado.")
                    }
                } else if selected != nil, card.actions.count > 2 {
                    Button { withAnimation(Veto.Motion.settle) { self.selected = nil } } label: {
                        Label("Trocar resposta", systemImage: "arrow.left.arrow.right")
                    }
                    .buttonStyle(VetoButtonStyle())
                    .accessibilityHint("Mostra as outras respostas. Nada é enviado.")
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 14)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(Veto.ink)
        .presentationDetents(type.isAccessibilitySize ? [.large] : [.height(height + 8), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Veto.Radius.stage)
        .presentationBackground {
            LinearGradient(colors: [Color(hex: Veto.Glass.insetHex), Veto.canvas], startPoint: .top, endPoint: .bottom)
        }
        .tint(.white)
        .task { await store.loadEvidence(for: card) }
    }

    /// No choice yet: every answer as one full-width button, one under the other. Picking one sends nothing.
    private var choiceList: some View {
        VStack(spacing: Veto.Spacing.sm) {
            ForEach(card.actions) { action in
                Button { withAnimation(Veto.Motion.settle) { selected = action } } label: {
                    Text(action.label).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(VetoButtonStyle(primary: action.role == .primary, tall: true,
                                             tone: action.role == .destructive ? .destructive : nil))
                .accessibilityHint("Escolhe esta resposta. Nada é enviado.")
            }
        }
    }

    /// "Acontece" from the next step, "Se der errado" from the risk. Only what the card says.
    @ViewBuilder private func consequences(_ reading: MobileCardReading) -> some View {
        let pairs = [("Acontece", "Próximo passo"), ("Se der errado", "Risco")].compactMap { title, label in
            reading.rows.first { $0.label == label }.map { (title, $0.value) }
        }
        if !pairs.isEmpty {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
            layout {
                ForEach(pairs, id: \.0) { title, value in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.caption.weight(.semibold)).tracking(0.7).textCase(.uppercase).foregroundStyle(Veto.mist)
                        // Never cut what happens or what can go wrong: the sheet grows and scrolls instead.
                        Text(MobileCardReading.highlighted(value)).font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .vetoGlass(radius: 14)
                    .accessibilityElement(children: .combine)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
