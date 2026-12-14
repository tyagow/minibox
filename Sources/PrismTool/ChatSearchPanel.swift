import MiniBoxCore
import SwiftUI

/// Where the search opens from: the field of the list, or the magnifier of the rail.
struct ChatSearchAnchor: Equatable {
    let bounds: Anchor<CGRect>
    let attachment: MiniBoxFloatingPanelLayout.Attachment
}

struct ChatSearchAnchorKey: PreferenceKey {
    static let defaultValue: ChatSearchAnchor? = nil
    static func reduce(value: inout ChatSearchAnchor?, nextValue: () -> ChatSearchAnchor?) { value = nextValue() ?? value }
}

extension View {
    /// Marks the control that opens the search, so the panel hangs from it.
    func chatSearchAnchor(_ attachment: MiniBoxFloatingPanelLayout.Attachment) -> some View {
        anchorPreference(key: ChatSearchAnchorKey.self, value: .bounds) { ChatSearchAnchor(bounds: $0, attachment: attachment) }
    }
}

/// Search in every conversation. It grows out of the control that opened it, as tall as its results and never
/// the whole window. Arrows choose, Return opens the conversation at the matching turn, Esc closes.
struct ChatSearchPanel: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var model: ChatSearchModel
    /// The most height the panel may use where it hangs.
    let maxHeight: CGFloat
    let onOpen: (ChatSearchModel.Target) -> Void
    let onClose: () -> Void
    @FocusState private var isFocused: Bool
    @State private var contentHeight: CGFloat = 0

    /// Space between the panel edge and the field, so the field lands where the list's field was.
    static let inset: CGFloat = 6

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous) }

    private var chromeHeight: CGFloat {
        metrics.controlHeight(32) + metrics.controlHeight(28) + metrics.controlHeight(26) + metrics.space(Self.inset) * 2 + metrics.space(12)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            field.padding(metrics.space(Self.inset))
            status
            Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1)
            results
            footer
        }
        // Nearly opaque, so the conversation under the panel never mixes with the results.
        .background {
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .withinWindow)
                MiniBoxTheme.Obsidian.elevated.opacity(0.96)
            }
            .clipShape(shape)
        }
        .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 1))
        .clipShape(shape)
        .shadow(color: .black.opacity(0.45), radius: 22, y: 10)
        .environment(\.colorScheme, .dark)
        .onAppear(perform: focus)
        .onChange(of: model.focusTrigger) { focus() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Buscar nas conversas")
    }

    private func focus() {
        Task { @MainActor in
            isFocused = false
            await Task.yield()
            isFocused = true
        }
    }

    // MARK: Field

    private var field: some View {
        let field = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        return HStack(spacing: metrics.space(7)) {
            Image(systemName: "magnifyingglass").foregroundStyle(prismAccent)
            TextField("Buscar nas conversas", text: $model.query).textFieldStyle(.plain)
                .foregroundStyle(MiniBoxTheme.Obsidian.ink).focused($isFocused)
                .onSubmit { model.selected.map(onOpen) }
            if model.isSearching { ProgressView().controlSize(.mini) }
            if !model.query.isEmpty {
                Button { model.query = ""; focus() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(MiniBoxTheme.Obsidian.faint)
                        .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).miniBoxIconLabel(name: "Limpar a busca", side: .bottom)
            }
        }
        .font(metrics.font(.callout))
        .padding(.leading, metrics.space(10)).padding(.trailing, metrics.space(2))
        .frame(height: metrics.controlHeight(32))
        .background(Color.white.opacity(0.07), in: field)
        .overlay(field.strokeBorder(prismAccent.opacity(0.55)))
    }

    /// The kinds of conversation as icons on the left, the state in words on the right.
    private var status: some View {
        HStack(spacing: metrics.space(2)) {
            ForEach(PrismSessionFilter.allCases) { option in
                ChatIconButton(option.symbolName, option.title, isOn: model.filter == option) {
                    model.filter = model.filter == option && option != .all ? .all : option
                }
            }
            Spacer(minLength: metrics.space(8))
            Text(model.summary).font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.muted).lineLimit(1)
                .contentTransition(.opacity)
        }
        .padding(.horizontal, metrics.space(8)).padding(.bottom, metrics.space(6))
        .frame(height: metrics.controlHeight(28) + metrics.space(6))
    }

    // MARK: Results

    @ViewBuilder private var results: some View {
        let limit = max(metrics.controlHeight(40) * 2, maxHeight - chromeHeight)
        if model.isEmptyQuery, model.recent.isEmpty {
            message("bubble.left", "Suas conversas aparecem aqui", "Comece uma conversa e ela fica guardada para buscar.")
        } else if !model.isEmptyQuery, model.groups.isEmpty, !model.isSearching || model.answered == model.query {
            if model.isSearching { message("magnifyingglass", "Buscando…", " ") } else { noResults }
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: metrics.space(1)) {
                        if model.isEmptyQuery { recentRows } else { groupRows }
                        if !model.isEmptyQuery, model.total > model.groups.count {
                            Text("Mostrando \(model.groups.count) de \(model.total). Escreva mais uma palavra para afinar.")
                                .font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                                .frame(maxWidth: .infinity).padding(.vertical, metrics.space(10))
                        }
                    }
                    .padding(metrics.space(6))
                    .background(GeometryReader { geo in Color.clear.preference(key: ChatSearchHeightKey.self, value: ceil(geo.size.height)) })
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(contentHeight > 0 ? contentHeight : limit, limit))
                .onPreferenceChange(ChatSearchHeightKey.self) { contentHeight = $0 }
                .onChange(of: model.selectedID) { _, id in
                    guard let id else { return }
                    withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.fade) { reader.scrollTo(id) }
                }
            }
        }
    }

    private var recentRows: some View {
        ForEach(model.recent, id: \.id) { entry in
            let id = entry.id.uuidString
            ChatSearchRow(isSelected: model.selected?.id == id, onHover: { model.selectedID = id },
                          action: { onOpen(.init(id: id, conversation: entry.id, turn: nil)) }) {
                HStack(spacing: metrics.space(8)) {
                    Image(systemName: entry.isPinned ? "pin.fill" : "bubble.left").font(metrics.font(.caption))
                        .foregroundStyle(entry.isPinned ? MiniBoxTheme.signalAmber : MiniBoxTheme.Obsidian.faint).frame(width: metrics.icon(16))
                    Text(PrismCardSession.displayTitle(entry.title)).font(metrics.font(.body).weight(.medium))
                        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    Spacer(minLength: metrics.space(8))
                    Text(ChatSearchText.age(entry.updatedAt)).font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.faint)
                }
            }
            .id(id)
        }
    }

    private var groupRows: some View {
        ForEach(model.groups) { group in
            let id = group.id.uuidString
            ChatSearchRow(isSelected: model.selected?.id == id, onHover: { model.selectedID = id },
                          action: { onOpen(.init(id: id, conversation: group.id, turn: nil)) }) {
                HStack(spacing: metrics.space(8)) {
                    Image(systemName: group.isPinned ? "pin.fill" : "bubble.left.fill").font(metrics.font(.caption))
                        .foregroundStyle(group.isPinned ? MiniBoxTheme.signalAmber : prismAccent).frame(width: metrics.icon(16))
                    ChatSearchText.marked(group.title, group.titleMarks).font(metrics.font(.body).weight(.semibold))
                        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    Spacer(minLength: metrics.space(8))
                    Text(ChatSearchText.detail(group)).font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.faint)
                }
            }
            .padding(.top, group.id == model.groups.first?.id ? 0 : metrics.space(6))
            .id(id)
            ForEach(group.hits) { hit in
                ChatSearchRow(isSelected: model.selected?.id == hit.id, onHover: { model.selectedID = hit.id },
                              action: { onOpen(.init(id: hit.id, conversation: group.id, turn: hit.turn)) }) {
                    HStack(alignment: .firstTextBaseline, spacing: metrics.space(8)) {
                        Text(hit.part == .question ? "Você" : hit.part == .answer ? "IA" : "")
                            .font(metrics.font(.micro).weight(.semibold)).foregroundStyle(MiniBoxTheme.Obsidian.faint)
                            .fixedSize().frame(minWidth: metrics.icon(28) * metrics.text, alignment: .trailing)
                        ChatSearchText.marked(hit.excerpt, hit.marks).font(metrics.font(.callout))
                            .foregroundStyle(MiniBoxTheme.Obsidian.muted).lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, metrics.space(6))
                }
                .id(hit.id)
            }
        }
    }

    private var noResults: some View {
        VStack(spacing: metrics.space(8)) {
            message("magnifyingglass", "Nada com “\(model.query)”",
                    model.filter == .all ? "Tente outra palavra." : "Tente outra palavra ou busque em todos os tipos.")
            if model.filter != .all {
                Button("Buscar em todos os tipos") { model.filter = .all }.buttonStyle(ChatActionButton())
            }
        }
        .padding(.bottom, metrics.space(model.filter == .all ? 0 : 14))
    }

    private func message(_ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: metrics.space(6)) {
            Image(systemName: symbol).font(.system(size: metrics.icon(18))).foregroundStyle(prismAccent.opacity(0.8))
            Text(title).font(metrics.font(.body).weight(.semibold)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
            Text(detail).font(metrics.font(.callout)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity).padding(.vertical, metrics.space(22)).padding(.horizontal, metrics.space(16))
    }

    private var footer: some View {
        HStack(spacing: metrics.space(14)) {
            Text("↑↓ escolher")
            Text(model.selected?.turn == nil ? "↩ abrir" : "↩ abrir no trecho")
            Spacer(minLength: 0)
            Text("esc fechar")
        }
        .font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.faint).lineLimit(1)
        .padding(.horizontal, metrics.space(12)).frame(height: metrics.controlHeight(26))
        .overlay(alignment: .top) { Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1) }
    }
}

private struct ChatSearchHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// One row of the search: a conversation or one of its lines. The arrows and the pointer select the same way.
struct ChatSearchRow<Label: View>: View {
    @Environment(\.miniboxScale) private var metrics
    let isSelected: Bool
    let onHover: () -> Void
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        Button(action: action) {
            label
                .lineLimit(1)
                .padding(.leading, metrics.space(8)).padding(.trailing, metrics.space(30)).padding(.vertical, metrics.space(6))
                .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(30), alignment: .leading)
                .background(isSelected ? prismAccent.opacity(0.17) : .clear, in: shape)
                .overlay(alignment: .trailing) {
                    if isSelected {
                        Image(systemName: "return").font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                            .padding(.trailing, metrics.space(8))
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onContinuousHover { phase in if case .active = phase, !isSelected { onHover() } }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The words of the search rows.
enum ChatSearchText {
    /// The text with the found words in bold violet on a soft violet wash.
    static func marked(_ text: String, _ marks: [Range<Int>]) -> Text {
        var attributed = AttributedString(text)
        let count = text.count
        for mark in marks where mark.lowerBound >= 0 && mark.upperBound <= count {
            let lower = attributed.index(attributed.startIndex, offsetByCharacters: mark.lowerBound)
            let upper = attributed.index(attributed.startIndex, offsetByCharacters: mark.upperBound)
            attributed[lower..<upper].foregroundColor = prismAccent
            attributed[lower..<upper].backgroundColor = prismAccent.opacity(0.16)
            attributed[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
        }
        return Text(attributed)
    }

    static func detail(_ group: ChatSearchGroup, now: Date = .now) -> String {
        let lines = group.hitCount == 0 ? nil : "\(group.hitCount) \(group.hitCount == 1 ? "trecho" : "trechos")"
        return [age(group.updatedAt, now: now), lines].compactMap { $0 }.joined(separator: " · ")
    }

    static func age(_ date: Date, now: Date = .now) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return "agora" }
        if minutes < 60 { return "há \(minutes) min" }
        if minutes < 24 * 60 { return "há \(minutes / 60) h" }
        let days = minutes / (24 * 60)
        if days < 7 { return days == 1 ? "ontem" : "há \(days) dias" }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "pt_BR")))
    }
}
