import MiniBoxCore
import SwiftUI

extension PrismChatMode {
    /// Each mode has one light color. The dock, the field border and the send button share it.
    var color: Color {
        switch self {
        case .fast: return Color(red: 1.0, green: 0.80, blue: 0.38)
        case .web: return Color(red: 0.46, green: 0.77, blue: 1.0)
        case .visual: return Color(red: 0.82, green: 0.66, blue: 1.0)
        case .deep: return Color(red: 0.42, green: 0.88, blue: 0.74)
        }
    }

    /// The field shows this while the pointer is on the icon, so the user sees what the mode does before the click.
    var promise: String {
        switch self {
        case .fast: return "Pergunte qualquer coisa…"
        case .web: return "Pesquisar na web, com fontes…"
        case .visual: return "O que você quer ver em um diagrama?"
        case .deep: return "Pergunte algo que precisa de análise…"
        }
    }

    /// Reads the draft on this Mac and points at a better mode. It never switches by itself.
    static func suggestion(for draft: String) -> PrismChatMode? {
        let text = draft.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
        let words = Set(text.split { !$0.isLetter && $0 != "-" }.map(String.init))
        let cues: [(PrismChatMode, Set<String>)] = [
            (.visual, ["diagrama", "fluxograma", "desenhe", "desenha", "organograma", "grafico", "diagram", "flowchart"]),
            (.web, ["noticia", "noticias", "preco", "precos", "cotacao", "lancamento", "pesquise", "pesquisa", "news", "price", "latest"]),
            (.deep, ["analise", "analisa", "compare", "compara", "estrategia", "planeje", "trade-off", "analyze"])
        ]
        return cues.first { !$0.1.isDisjoint(with: words) }?.0
    }
}

struct PrismDockItem: Identifiable {
    let id: String
    let symbol: String
    let title: String
    var hint = ""
    var color: Color = .white
    var isOn = false
    /// One selected item per group. Its highlight glides from icon to icon.
    var isExclusive = false
    var isSuggested = false
    var isDisabled = false
    let action: () -> Void
}

/// Icons that answer to the pointer: the icon grows, its neighbors follow, and its name appears beside it.
/// Nothing moves sideways, so a target never slides away from the hand.
struct PrismToolDock: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let groups: [[PrismDockItem]]
    @Binding var hovered: String?
    var size: CGFloat = 34
    var showsActiveTitle = true
    var isFramed = true
    var labelEdge: VerticalEdge = .top
    @Namespace private var glide
    @State private var bounces: [String: Int] = [:]

    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.68) }
    private var side: CGFloat { metrics.controlHeight(size) }

    private func shape(_ padding: CGFloat = 0) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: side * 0.34 + metrics.space(padding), style: .continuous)
    }

    var body: some View {
        HStack(spacing: metrics.space(2)) {
            ForEach(groups.indices, id: \.self) { index in
                if index > 0 {
                    Capsule().fill(.white.opacity(0.14)).frame(width: 1, height: side * 0.5).padding(.horizontal, metrics.space(5))
                }
                ForEach(groups[index]) { item in button(item, in: groups[index], group: index) }
            }
        }
        .padding(isFramed ? metrics.space(4) : 0)
        .background {
            if isFramed {
                shape(4).fill(Color(red: 0.095, green: 0.102, blue: 0.128)).overlay(shape(4).strokeBorder(.white.opacity(0.11)))
            }
        }
        .fixedSize()
        .animation(spring, value: hovered)
        .animation(spring, value: groups.joined().filter(\.isOn).map(\.id))
    }

    private func button(_ item: PrismDockItem, in group: [PrismDockItem], group index: Int) -> some View {
        let isHot = hovered == item.id && !item.isDisabled
        let isLit = item.isOn || isHot || item.isSuggested
        let showsTitle = item.isOn && item.isExclusive && showsActiveTitle
        return Button {
            bounce(item)
            item.action()
        } label: {
            HStack(spacing: metrics.space(6)) {
                Image(systemName: item.symbol)
                    .font(.system(size: metrics.icon(size * 0.44), weight: .semibold))
                    .symbolEffect(.bounce, value: bounces[item.id, default: 0])
                    .symbolEffect(.pulse, isActive: item.isSuggested && !reduceMotion)
                    .scaleEffect(magnification(item, in: group))
                    .offset(y: isHot && !reduceMotion ? (labelEdge == .top ? -2 : 2) : 0)
                if showsTitle {
                    Text(item.title).font(metrics.font(.callout).weight(.semibold)).lineLimit(1)
                        .transition(.opacity)
                }
            }
            .foregroundStyle(isLit ? item.color : .white.opacity(0.74))
            .padding(.horizontal, showsTitle ? metrics.space(11) : 0)
            .frame(minWidth: side, minHeight: side)
            .background {
                if item.isOn {
                    shape().fill(item.color.opacity(0.17)).overlay(shape().strokeBorder(item.color.opacity(0.42)))
                        .matchedGeometryEffect(id: item.isExclusive ? "group-\(index)" : item.id, in: glide)
                } else if isHot { shape().fill(.white.opacity(0.09)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(item.isDisabled).opacity(item.isDisabled ? 0.4 : 1)
        .overlay(alignment: labelEdge == .top ? .top : .bottom) {
            if isHot || (item.isSuggested && hovered == nil) {
                label(item).offset(y: (labelEdge == .top ? -1 : 1) * (metrics.controlHeight(26) + metrics.space(8)))
                    .transition(reduceMotion ? .opacity
                        : .scale(scale: 0.6, anchor: labelEdge == .top ? .bottom : .top).combined(with: .opacity))
            }
        }
        .zIndex(isHot ? 1 : 0)
        .onHover { inside in
            if inside {
                hovered = item.id
                bounce(item)
            } else if hovered == item.id { hovered = nil }
        }
        .accessibilityLabel(item.title).accessibilityHint(item.hint)
        .accessibilityAddTraits(item.isOn ? .isSelected : [])
    }

    private func label(_ item: PrismDockItem) -> some View {
        HStack(spacing: metrics.space(6)) {
            Text(item.isSuggested ? "Usar \(item.title)?" : item.title).fontWeight(.semibold).foregroundStyle(.white)
            if !item.hint.isEmpty { Text(item.hint).foregroundStyle(.white.opacity(0.66)) }
        }
        .font(metrics.font(.caption)).lineLimit(1)
        .padding(.horizontal, metrics.space(10)).frame(height: metrics.controlHeight(26))
        .background(Color(red: 0.17, green: 0.18, blue: 0.22), in: shape())
        .overlay(shape().strokeBorder(item.color.opacity(0.45)))
        .shadow(color: .black.opacity(0.4), radius: 8, y: 3)
        .fixedSize().allowsHitTesting(false)
    }

    private func bounce(_ item: PrismDockItem) {
        guard !reduceMotion, !item.isDisabled else { return }
        bounces[item.id, default: 0] += 1
    }

    private func magnification(_ item: PrismDockItem, in group: [PrismDockItem]) -> CGFloat {
        guard !reduceMotion, let hovered, let center = group.firstIndex(where: { $0.id == hovered }),
              let position = group.firstIndex(where: { $0.id == item.id }) else { return 1 }
        switch abs(center - position) {
        case 0: return 1.24
        case 1: return 1.09
        default: return 1
        }
    }
}
