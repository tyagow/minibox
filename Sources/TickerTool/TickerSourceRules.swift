import Foundation
import MiniBoxCore
import SwiftUI

extension TickerItem {
    var requestedByUser: Bool { messageType == "report" || messageType == "requested" }
    var isReport: Bool { messageType == "report" || category == "report" || category == "relatorio" }
    var sourceName: String { TickerAIChannelFilterState.channelName(for: self) }
    var sourceKey: String { TickerAIChannelFilterState.channelID(of: self) }
}

struct TickerSourceRule: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case automatic = "Filtro da IA"
        case all = "Tudo"
        case decisions = "Só decisões"
        case urgent = "Só urgente"
        case mute = "Silenciar"
        case daily = "Resumo diário"
    }
    var name: String
    var mode: Mode = .automatic
    var keywords = ""

    /// Matching topics are explicit exceptions, even on a silenced source.
    func allows(_ item: TickerItem) -> Bool? {
        if !keywords.isEmpty {
            let fields = [item.text, item.details, item.channel, item.category, item.fullContent].compactMap { $0 }
            for word in keywords.split(separator: ",") {
                let term = word.trimmingCharacters(in: .whitespacesAndNewlines)
                if !term.isEmpty, fields.contains(where: { $0.localizedStandardContains(term) }) { return true }
            }
        }
        switch mode {
        case .automatic: return nil
        case .all: return true
        case .decisions: return TickerAIChannelFilterState.isDecision(item)
        case .urgent: return item.priority != .normal
        case .mute, .daily: return false
        }
    }
}

struct TickerSavedTopic: Codable, Hashable {
    let source: String
    let channel: String

    init(_ item: TickerItem) {
        source = item.sourceName
        channel = item.channel
    }

    var title: String { source + " · #" + channel }
}

enum TickerRadarLens: Hashable {
    case urgent, requests, sources, reports, topic(TickerSavedTopic)

    var title: String {
        switch self {
        case .urgent: "Urgente agora"
        case .requests: "Pedidos por você"
        case .sources: "Por fonte"
        case .reports: "Relatórios"
        case .topic(let topic): topic.title
        }
    }

    var icon: String {
        switch self {
        case .urgent: "bolt"
        case .requests: "person.crop.circle"
        case .sources: "person.3"
        case .reports: "doc.text"
        case .topic: "bookmark.fill"
        }
    }

    func matches(_ item: TickerItem) -> Bool {
        switch self {
        case .urgent: item.priority != .normal
        case .requests: item.requestedByUser
        case .sources: true
        case .reports: item.isReport
        case .topic(let topic): item.channel == topic.channel && item.sourceKey == TickerAIChannelFilterState.channelID(for: topic.source)
        }
    }
}

extension TickerReader {
    func rule(for name: String) -> TickerSourceRule {
        sourceRules[TickerAIChannelFilterState.channelID(for: name)] ?? .init(name: name)
    }

    func setRule(_ rule: TickerSourceRule) {
        let key = TickerAIChannelFilterState.channelID(for: rule.name)
        sourceRules[key] = rule.mode == .automatic && rule.keywords.isEmpty ? nil : rule
    }

    func filterExplanation(_ item: TickerItem) -> String {
        if let rule = sourceRules[item.sourceKey], rule.allows(item) == false {
            return "Regra da fonte · " + rule.mode.rawValue
        }
        let reason = reading(for: item)?.reason ?? ""
        return "Filtrado pela IA: " + (reason.isEmpty ? "rotina" : reason)
    }
}

struct TickerSourceEditor: View {
    @Environment(\.miniboxScale) private var metrics
    let reader: TickerReader
    let name: String

    var body: some View {
        let rule = reader.rule(for: name)
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            Text(name).font(metrics.font(15, weight: .semibold))
            ForEach(TickerSourceRule.Mode.allCases, id: \.self) { mode in
                Button {
                    var changed = rule
                    changed.mode = mode
                    reader.setRule(changed)
                } label: {
                    HStack {
                        Text(mode.rawValue)
                        Spacer()
                        if mode == rule.mode { Image(systemName: "checkmark").foregroundStyle(TickerTheme.radar) }
                    }
                    .padding(.horizontal, metrics.space(10))
                    .frame(minHeight: metrics.controlHeight(30))
                    .background(Color.white.opacity(mode == rule.mode ? 0.09 : 0), in: Capsule())
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(mode == rule.mode ? .isSelected : [])
            }
            Divider()
            Text("Sempre mostrar estes assuntos").font(metrics.font(12, weight: .semibold))
            TextField("Palavras separadas por vírgulas", text: Binding(get: { rule.keywords }, set: { value in
                var changed = reader.rule(for: name)
                changed.keywords = value
                reader.setRule(changed)
            }))
            Text("Pedidos seus, perguntas abertas e itens fixados continuam visíveis.")
                .font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(metrics.font(13)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
        .padding(metrics.space(16)).frame(width: 290 * metrics.text)
        .background(MiniBoxTheme.Obsidian.canvas).environment(\.colorScheme, .dark)
    }
}

struct TickerSourceButton: View {
    let reader: TickerReader
    let name: String
    @State private var editing = false

    var body: some View {
        MiniBoxBarButton(icon: "slider.horizontal.3", "Regras de " + name,
                         color: TickerTheme.radar, isOn: editing) { editing.toggle() }
            .popover(isPresented: $editing) { TickerSourceEditor(reader: reader, name: name) }
    }
}

/// Settings and the Radar use the very same editor and reader.
public struct TickerSourceRuleList: View {
    let reader: TickerReader
    @Environment(\.miniboxScale) private var metrics

    public init(reader: TickerReader) { self.reader = reader }

    public var body: some View {
        ForEach(reader.sourceRules.keys.sorted(), id: \.self) { key in
            if let rule = reader.sourceRules[key] {
                HStack {
                    TickerSourceButton(reader: reader, name: rule.name)
                    Text(rule.name).font(metrics.font(13, weight: .medium))
                    Spacer()
                    Text([rule.mode.rawValue, rule.keywords].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(metrics.font(12)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                }
            }
        }
    }
}

struct TickerCardSourceTools: View {
    let controller: TickerHUDController
    let item: TickerItem

    var body: some View {
        let reader = controller.reader
        let topic = TickerSavedTopic(item)
        let saved = reader.savedTopics.contains(topic)
        HStack(spacing: 0) {
            TickerHistoryButton(controller: controller, item: item)
            TickerSourceButton(reader: reader, name: item.sourceName)
            MiniBoxBarButton(icon: saved ? "bookmark.fill" : "bookmark", (saved ? "Remover vista " : "Salvar vista ") + topic.title,
                             color: TickerTheme.radar, isOn: saved) {
                if saved {
                    reader.savedTopics.removeAll { $0 == topic }
                    if controller.lens == .topic(topic) { controller.lens = nil }
                } else {
                    reader.savedTopics.insert(topic, at: 0)
                }
            }
        }
    }
}
