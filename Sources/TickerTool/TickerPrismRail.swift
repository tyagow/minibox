import MiniBoxCore
import SwiftUI

extension TickerMiniApp: MiniBoxTickerSurfaceBridge {
    var railItems: [TickerItem] {
        store.visibleItems(mutedChannels: config.mutedChannels, focusFilter: config.focusFilter,
                           appContextFocusChannels: config.appContextFocusChannels)
    }

    public var feedSnapshot: MiniBoxTickerFeedSnapshot {
        let items = railItems
        return .init(total: items.count, pending: items.filter(\.hasPendingInteraction).count)
    }

    public func setDetached(_ detached: Bool) {
        if detached { hudController.showHUD(userInitiated: true) }
        else { hudController.hideHUD() }
    }

    public func makeRail() -> AnyView { AnyView(TickerPrismRail(app: self)) }
}

struct TickerStatusPill: View {
    let item: TickerItem

    var body: some View {
        let tint = item.hasPendingInteraction ? Color.orange : Color.secondary
        Text(TickerAILayerEngine.statusLabel(for: item))
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(tint.opacity(0.13), in: Capsule())
            .fixedSize()
    }
}

private struct TickerPrismRail: View {
    let app: TickerMiniApp
    @State private var selection: UUID?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            let items = app.railItems
            let selected = items.first { $0.id == selection }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    if let selected {
                        Button { selection = nil } label: { Label("Fila", systemImage: "chevron.left") }
                        Spacer()
                        Button { app.hudController.presentInspectPanel(for: selected) } label: {
                            Label("Detalhe", systemImage: "macwindow.on.rectangle")
                        }.help("Abrir cartão em janela própria")
                    } else {
                        Text("Ticker").font(.headline)
                        Text("\(items.count)").foregroundStyle(.secondary).monospacedDigit()
                        Spacer()
                    }
                    Button { MiniBoxUnifiedSurfaceBus.shared.detach() } label: {
                        Label("Separar", systemImage: "arrow.up.right")
                    }.help("Separar HUD")
                    Button { MiniBoxUnifiedSurfaceBus.shared.toggle() } label: {
                        Image(systemName: "xmark").frame(width: 18, height: 18)
                    }.help("Ocultar Ticker (⌘T)")
                }
                .buttonStyle(.plain).font(.callout).padding(14)
                Divider()
                if let selected {
                    TickerCommandDeck(item: selected, store: app.store, style: .hud(isLight: false), accent: .orange)
                        .id(selected.id)
                } else if items.isEmpty {
                    ContentUnavailableView("Fila em dia", systemImage: "tray", description: Text("As mensagens dos agentes aparecem aqui."))
                } else {
                    feed(items)
                }
            }
            .onChange(of: selected?.id) { _, id in if id == nil { selection = nil } }
        }
    }

    private func feed(_ items: [TickerItem]) -> some View {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let clusters = TickerAILayerEngine.shared.buildSemanticClusters(for: items)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(clusters) { cluster in
                    Label(cluster.hasPendingAction ? "Pendentes" : cluster.title, systemImage: cluster.symbolName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(cluster.hasPendingAction ? Color.orange : .secondary)
                        .padding(.top, 8)
                    ForEach(cluster.itemIDs, id: \.self) { id in
                        if let item = byID[id] {
                            Button { selection = id } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        TickerStatusPill(item: item)
                                        Text(item.source).lineLimit(1)
                                        Spacer()
                                        Text(item.shortAgeLabel == "now" ? "agora" : item.shortAgeLabel)
                                    }.font(.caption).foregroundStyle(.secondary)
                                    Text(TickerAILayerEngine.shared.cleanLayer1Title(for: item))
                                        .font(.system(size: 13, weight: .medium)).lineLimit(2)
                                    Text(TickerAILayerEngine.shared.cleanLayer1Takeaway(for: item))
                                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                                }
                                .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                                .background((item.hasPendingInteraction ? Color.orange : .white)
                                    .opacity(item.hasPendingInteraction ? 0.11 : 0.055), in: RoundedRectangle(cornerRadius: 12))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.padding(12)
        }
    }
}

struct TickerCommandDeck: View {
    let item: TickerItem
    let store: TickerStore
    let style: TickerVisualStyle
    let accent: Color

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    TickerStatusPill(item: item)
                    Text(item.source).font(.caption).foregroundStyle(style.secondaryText)
                }
                Text(TickerAILayerEngine.shared.cleanLayer1Title(for: item))
                    .font(.headline).foregroundStyle(style.primaryText).textSelection(.enabled)
                TickerGenerativeDetailView(item: item, style: style, accent: accent, onHeightChanged: nil, store: store)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
