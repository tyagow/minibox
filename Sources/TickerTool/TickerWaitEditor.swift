import SwiftUI

struct TickerWaitEditor: View {
    let store: TickerStore
    let item: TickerItem
    let onDeferred: () -> Void
    @State private var matcher = TickerReturnConditionEngine.Matcher()
    @State private var stale = false

    private func bounded(_ field: Binding<String>) -> Binding<String> {
        Binding(get: { field.wrappedValue }, set: {
            field.wrappedValue = String($0.prefix(TickerReturnConditionEngine.Matcher.limit))
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Me devolva quando…", systemImage: "clock.arrow.circlepath").font(.headline)
            TextField("Origem contém, ex. Claude", text: bounded($matcher.sourceContains))
            Picker("Evento", selection: $matcher.kind) {
                ForEach(TickerReturnConditionEngine.Kind.allCases, id: \.self) { kind in
                    Text(kind.rawValue).tag(kind)
                }
            }
            DisclosureGroup("Restringir a atualização") {
                Picker("Cartão", selection: $matcher.linkedItemID) {
                    Text("Qualquer outro").tag(UUID?.none)
                    ForEach(store.activeItems.filter { $0.id != item.id && $0.streamID == nil }) { card in
                        Text("\(card.waitSource) · \(card.text.prefix(34))").tag(Optional(card.id))
                    }
                }
                TextField("Canal", text: bounded($matcher.channel))
                TextField("Chave de deduplicação", text: bounded($matcher.dedupeKey))
                TextField("Texto obrigatório", text: bounded($matcher.requiredText))
                TextField("Revisão exata", text: bounded($matcher.revisionToken))
            }
            Text("O cartão volta com a evidência. Só você pode enviar a resposta.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if stale { Text("O pedido mudou. Reabra para revisar.").foregroundStyle(.orange) }
            Button("Aguardar") {
                guard let current = store.items.first(where: { $0.id == item.id }),
                      TickerDecisionSession.Key(item) == TickerDecisionSession.Key(current),
                      store.returns.wait(for: current, matching: matcher) else { stale = true; return }
                onDeferred()
            }.buttonStyle(.borderedProminent).disabled(!matcher.valid)
        }.textFieldStyle(.roundedBorder).padding(16).frame(width: 318)
    }
}
