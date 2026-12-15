import MiniBoxCore
import SwiftUI

struct TickerContextPicker: View {
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let store: TickerStore
    let draft: TickerDecisionSession.Draft
    let context: TickerConnectedContext
    @State private var picking = false
    @State private var inspecting: TickerContextSource?
    private let vault = MiniBoxContextVault.shared

    var body: some View {
        TickerCardActionFlowLayout(spacing: metrics.space(6), lineSpacing: metrics.space(6)) {
            Button { picking.toggle() } label: {
                Label("Contexto", systemImage: "plus").padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(5))
                    .background(.mint.opacity(0.12), in: Capsule())
                    .overlay(Capsule().strokeBorder(.mint.opacity(0.28)))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.mint)
            .popover(isPresented: $picking) { picker.miniBoxPopoverGlass() }
            ForEach(context.sources.filter { $0.id.source != "prism" }) { source in
                chip(source.label, sources: [source])
            }
            let prism = context.sources.filter { $0.id.source == "prism" }
            if !prism.isEmpty {
                chip("Chat · \(prism.count) \(prism.count == 1 ? "trecho" : "trechos")", sources: prism)
            }
        }
        .font(metrics.font(.caption).weight(.semibold))
        .popover(item: $inspecting) { selected in
            ScrollView {
                VStack(alignment: .leading, spacing: metrics.space(12)) {
                    ForEach(selected.id.source == "prism" ? context.sources.filter { $0.id.source == "prism" } : [selected]) { source in
                        Text(source.label).font(metrics.font(.headline))
                        Text(source.evidence).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(metrics.space(16)).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(width: 350, height: 230).miniBoxPopoverGlass()
        }
    }

    private func chip(_ label: String, sources: [TickerContextSource]) -> some View {
        HStack(spacing: metrics.space(7)) {
            Button(label) { inspecting = sources.first }.buttonStyle(.plain)
            Button {
                for source in sources { remove(source.id) }
            } label: { Image(systemName: "xmark").font(metrics.iconFont(9, weight: .bold)) }
            .miniBoxIconLabel(name: "Remover \(label)")
        }.buttonStyle(.plain).padding(.horizontal, metrics.space(9)).padding(.vertical, metrics.space(5)).background(.secondary.opacity(0.13), in: Capsule())
    }

    private func remove(_ ref: MiniBoxContextReference) {
        draft.references.removeAll { $0.source == ref.source && $0.itemID == ref.itemID }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            HStack {
                Label("Contexto local", systemImage: "lock").font(metrics.font(.headline))
                Spacer()
                MiniBoxContextButton()
                Button("Pronto") { picking = false }.buttonStyle(.plain).foregroundStyle(.mint)
            }
            Text("Só o texto que você revisar e enviar chega ao agente.").font(metrics.font(.caption)).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: metrics.space(8)) {
                    Text("Cartões").foregroundStyle(.secondary)
                    ForEach(store.activeItems.filter { $0.id != item.id }) { card in
                        option(TickerContextSource(card: card), label: "\(card.source) · \(card.text)")
                    }
                    Divider()
                    Text("Skills ativas").foregroundStyle(.secondary)
                    ForEach(vault.entries.compactMap(TickerContextSource.init(skill:))) { source in
                        option(source, label: source.label)
                    }
                    Divider()
                    Text("Chat · fixados e recentes").foregroundStyle(.secondary)
                    ForEach(MiniBoxUnifiedSurfaceBus.shared.prismSnippets()) { snippet in
                        option(.init(snippet: snippet), label: (snippet.pinned ? "★ " : "") + snippet.title)
                    }
                }
            }
        }.padding(metrics.space(14)).frame(width: 330, height: 340).buttonStyle(.plain)
    }

    private func option(_ source: TickerContextSource, label: String) -> some View {
        let attached = context.snapshot.references.contains(source.id)
        return Button {
            if attached { remove(source.id) } else { draft.attach(source.id) }
        } label: {
            HStack {
                Image(systemName: attached ? "checkmark.circle.fill" : "plus.circle").foregroundStyle(.mint)
                Text(label).lineLimit(2).multilineTextAlignment(.leading)
                Spacer()
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!attached && context.sources.count >= 12)
    }
}
