import SwiftUI

public struct MiniBoxDockItem: Identifiable {
    public let id: String
    let symbol: String
    let title: String
    let hint: String
    let color: Color
    public let isOn: Bool
    /// One selected item per group. Its highlight glides from icon to icon.
    let isExclusive: Bool
    let isSuggested: Bool
    let isDisabled: Bool
    let action: () -> Void

    public init(id: String, symbol: String, title: String, hint: String = "", color: Color = .white, isOn: Bool = false,
                isExclusive: Bool = false, isSuggested: Bool = false, isDisabled: Bool = false, action: @escaping () -> Void) {
        self.id = id
        self.symbol = symbol
        self.title = title
        self.hint = hint
        self.color = color
        self.isOn = isOn
        self.isExclusive = isExclusive
        self.isSuggested = isSuggested
        self.isDisabled = isDisabled
        self.action = action
    }
}

/// Icons that answer to the pointer: the icon grows, its neighbors follow, and its name appears beside it.
/// Nothing moves sideways, so a target never slides away from the hand.
public struct MiniBoxToolDock: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let groups: [[MiniBoxDockItem]]
    @Binding var hovered: String?
    let size: CGFloat
    let showsActiveTitle: Bool
    let isFramed: Bool
    let labelEdge: VerticalEdge
    @Namespace private var glide
    @State private var bounces: [String: Int] = [:]

    public init(groups: [[MiniBoxDockItem]], hovered: Binding<String?>, size: CGFloat = 34,
                showsActiveTitle: Bool = true, isFramed: Bool = true, labelEdge: VerticalEdge = .top) {
        self.groups = groups
        _hovered = hovered
        self.size = size
        self.showsActiveTitle = showsActiveTitle
        self.isFramed = isFramed
        self.labelEdge = labelEdge
    }

    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.68) }
    private var side: CGFloat { metrics.controlHeight(size) }

    private func shape(_ padding: CGFloat = 0) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: side * 0.34 + metrics.space(padding), style: .continuous)
    }

    public var body: some View {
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

    private func button(_ item: MiniBoxDockItem, in group: [MiniBoxDockItem], group index: Int) -> some View {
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

    private func label(_ item: MiniBoxDockItem) -> some View {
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

    private func bounce(_ item: MiniBoxDockItem) {
        guard !reduceMotion, !item.isDisabled else { return }
        bounces[item.id, default: 0] += 1
    }

    private func magnification(_ item: MiniBoxDockItem, in group: [MiniBoxDockItem]) -> CGFloat {
        guard !reduceMotion, let hovered, let center = group.firstIndex(where: { $0.id == hovered }),
              let position = group.firstIndex(where: { $0.id == item.id }) else { return 1 }
        switch abs(center - position) {
        case 0: return 1.24
        case 1: return 1.09
        default: return 1
        }
    }
}
