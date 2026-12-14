import MiniBoxCore
import SwiftUI

/// Chat is violet everywhere: the rail, the selected row, the question bubble.
let prismAccent = Color(red: 0.733, green: 0.667, blue: 1)

enum ChatStyle {
    static let voidSRGB = MiniBoxTheme.SRGB(r: 7 / 255, g: 8 / 255, b: 11 / 255)
    static let canvasSRGB = MiniBoxTheme.SRGB(r: 11 / 255, g: 13 / 255, b: 18 / 255)
    static let elevatedSRGB = MiniBoxTheme.SRGB(r: 18 / 255, g: 21 / 255, b: 28 / 255)
    static let raisedSRGB = MiniBoxTheme.SRGB(r: 25 / 255, g: 29 / 255, b: 38 / 255)
    static let inkSRGB = MiniBoxTheme.SRGB(r: 237 / 255, g: 241 / 255, b: 247 / 255)
    static let mutedSRGB = MiniBoxTheme.SRGB(r: 182 / 255, g: 190 / 255, b: 203 / 255)
    static let faintSRGB = MiniBoxTheme.SRGB(r: 154 / 255, g: 163 / 255, b: 178 / 255)
    static let darkInkSRGB = MiniBoxTheme.SRGB(r: 7 / 255, g: 16 / 255, b: 19 / 255)

    static let void = voidSRGB.color
    static let canvas = MiniBoxTheme.Obsidian.canvas
    static let panel = Color(red: 14 / 255, green: 17 / 255, blue: 23 / 255)
    /// The conversation list and the rail: a solid panel alone, a frosted column on the main window's glass.
    static let column = MiniBoxGlassAwareFill(solid: panel, glass: MiniBoxTheme.GlassShell.column)
    static let columnLine = MiniBoxGlassAwareFill(solid: Color.white.opacity(0.07), glass: MiniBoxTheme.GlassShell.columnLine)
    /// The composer: a solid elevated card alone, a floating capsule of lighter glass on the main window.
    static let elevated = MiniBoxGlassAwareFill(solid: elevatedSRGB.color, glass: MiniBoxTheme.GlassShell.composer)
    static let raised = raisedSRGB.color
    /// A raised control inside the composer: solid alone, a lighter glass pill on the main window's glass.
    static let raisedOnGlass = MiniBoxGlassAwareFill(solid: raisedSRGB.color, glass: MiniBoxTheme.GlassShell.selected)
    static let control = Color(red: 0.102, green: 0.118, blue: 0.157)
    static let hairline = Color.white.opacity(0.07)
    static let hover = Color.white.opacity(0.05)
    static let specularTop = Color.white.opacity(0.09)
    static let specularBottom = Color.white.opacity(0.03)
    /// Dark text on bright accents (#071013): >9:1 on violet, amber, coral, and mint.
    static let ink = MiniBoxTheme.Obsidian.darkInk
}

/// A single visible, tooltipped control inside the composer action bar or message action row.
struct ChatActionItem: Identifiable {
    let id: String
    let symbol: String
    let title: String
    var hint: String = ""
    var color: Color = MiniBoxTheme.Obsidian.ink
    var isOn: Bool = false
    var isExclusive: Bool = false
    var isSuggested: Bool = false
    var isDisabled: Bool = false
    var calmWhenOn: Bool = false
    let action: () -> Void

    var helpText: String {
        hint.isEmpty ? title : "\(title) · \(hint)"
    }
}

/// Calm Obsidian floating tooltip rendered above a hovered or suggested ghost icon.
struct ChatActionTooltip: View {
    @Environment(\.miniboxScale) private var metrics
    let title: String
    let hint: String
    let accent: Color?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
        HStack(spacing: metrics.space(6)) {
            Text(title)
                .font(metrics.font(11.5, weight: .semibold))
                .foregroundStyle(MiniBoxTheme.Obsidian.ink)
            if !hint.isEmpty {
                Text(hint)
                    .font(metrics.font(10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .lineLimit(1)
        .padding(.horizontal, metrics.space(9))
        .frame(height: metrics.controlHeight(26))
        .background(ChatStyle.raised, in: shape)
        .overlay(shape.strokeBorder(accent?.opacity(0.32) ?? Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
        .fixedSize()
        .allowsHitTesting(false)
    }
}

/// Quiet Obsidian ghost icon row with crisp `1 × 16` `white 0.07` dividers between logical groups.
/// Used both inside the composer bottom bar and in the message action row.
struct ChatGhostActionBar: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let groups: [[ChatActionItem]]
    @Binding var hovered: String?
    var iconSize: CGFloat = 28
    var dividerHeight: CGFloat = 16
    var dividerPadding: CGFloat = 4
    var restingForeground: Color = MiniBoxTheme.Obsidian.faint
    @Namespace private var glide

    private var side: CGFloat { metrics.controlHeight(iconSize) }
    private var symbolSize: CGFloat { metrics.icon(iconSize <= 24 ? 12 : 13) * min(1.15, metrics.text) }

    var body: some View {
        HStack(spacing: metrics.space(2)) {
            ForEach(groups.indices, id: \.self) { index in
                if index > 0 {
                    Rectangle()
                        .fill(ChatStyle.hairline)
                        .frame(width: 1, height: dividerHeight)
                        .padding(.horizontal, metrics.space(dividerPadding))
                }
                ForEach(groups[index]) { item in
                    button(item, groupIndex: index)
                }
            }
        }
        .fixedSize()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78), value: groups.joined().filter(\.isOn).map(\.id))
    }

    private func button(_ item: ChatActionItem, groupIndex: Int) -> some View {
        let isHot = hovered == item.id && !item.isDisabled
        let shape = RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous)
        let activeInk = item.calmWhenOn ? MiniBoxTheme.Obsidian.ink : item.color
        let foreground: Color = {
            if item.isOn { return activeInk }
            if isHot { return MiniBoxTheme.Obsidian.ink }
            if item.isSuggested { return item.color }
            return restingForeground
        }()

        return Button(action: item.action) {
            Image(systemName: item.symbol)
                .font(.system(size: symbolSize, weight: .medium))
                .foregroundStyle(foreground)
                .frame(width: side, height: side)
                .background {
                    if item.isOn {
                        shape.fill(ChatStyle.raisedOnGlass)
                            .overlay(
                                shape.strokeBorder(
                                    item.calmWhenOn ? ChatStyle.hairline : item.color.opacity(0.28),
                                    lineWidth: 1
                                )
                            )
                            .matchedGeometryEffect(id: item.isExclusive ? "group-\(groupIndex)" : item.id, in: glide)
                    } else if isHot {
                        shape.fill(ChatStyle.hover)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(item.isDisabled)
        .opacity(item.isDisabled ? 0.38 : 1)
        .help(item.helpText)
        .accessibilityLabel(item.title)
        .accessibilityHint(item.hint)
        .accessibilityAddTraits(item.isOn ? .isSelected : [])
        .overlay(alignment: .top) {
            if isHot || (item.isSuggested && hovered == nil) {
                ChatActionTooltip(
                    title: item.isSuggested ? "Usar \(item.title)?" : item.title,
                    hint: item.hint,
                    accent: item.isSuggested ? item.color : nil
                )
                .offset(y: -(metrics.controlHeight(26) + metrics.space(6)))
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
            }
        }
        .zIndex(isHot ? 20 : 0)
        .onHover { inside in
            if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
        }
    }
}

/// Unified model & tier chip inside the Obsidian composer bottom bar.
struct ComposerModelPillButton: View {
    @Environment(\.miniboxScale) private var metrics
    let badge: String
    let isChanging: Bool
    let isReady: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: metrics.space(6)) {
                if isChanging {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle()
                        .fill(isReady ? MiniBoxTheme.signalGreen : MiniBoxTheme.Obsidian.faint.opacity(0.55))
                        .frame(width: 6, height: 6)
                }
                Text(isChanging ? "Carregando…" : badge)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: metrics.icon(9.5), weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.Obsidian.faint)
            }
            .font(metrics.font(.caption).weight(.medium))
            .foregroundStyle(MiniBoxTheme.Obsidian.ink)
            .padding(.horizontal, metrics.space(10))
            .frame(minHeight: metrics.controlHeight(26))
            .background(ChatStyle.raisedOnGlass, in: Capsule())
            .overlay {
                if isHovering {
                    Capsule().fill(ChatStyle.hover)
                }
            }
            .overlay(Capsule().strokeBorder(ChatStyle.hairline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Modelo: \(badge) (⌘M)")
        .accessibilityLabel("Modelo: \(badge)")
        .onHover { isHovering = $0 }
    }
}

struct ChatPrimaryButton: ButtonStyle {
    @Environment(\.miniboxScale) private var metrics
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(metrics.font(.callout).weight(.semibold)).foregroundStyle(ChatStyle.ink).lineLimit(1)
            .padding(.horizontal, metrics.space(13)).frame(minHeight: metrics.controlHeight(30))
            .background(prismAccent.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: metrics.corner(9)))
            .contentShape(Rectangle())
    }
}

struct ChatActionButton: ButtonStyle {
    @Environment(\.miniboxScale) private var metrics
    var role = MiniBoxTheme.ActionRole.secondary
    func makeBody(configuration: Configuration) -> some View {
        let token = MiniBoxTheme.actionToken(for: role)
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9))
        configuration.label
            .font(metrics.font(.callout).weight(.semibold)).foregroundStyle(token.foregroundColor).lineLimit(1)
            .padding(.horizontal, metrics.space(12)).frame(minHeight: metrics.controlHeight(30))
            .background(token.backgroundColor.opacity(configuration.isPressed ? 0.75 : 1), in: shape)
            .overlay(shape.strokeBorder(token.borderColor))
            .contentShape(Rectangle())
    }
}

/// An icon that moves under the pointer. Its name comes as a tooltip, or beside it with `title`.
struct ChatIconButton: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let symbol: String
    private let help: String
    private let title: String?
    private let color: Color
    private let isOn: Bool
    private let action: () -> Void
    @State private var isHovering = false
    @State private var bounces = 0

    init(_ symbol: String, _ help: String, title: String? = nil, color: Color = prismAccent, isOn: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.title = title
        self.color = color
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        let side = metrics.controlHeight(30)
        let shape = RoundedRectangle(cornerRadius: side * 0.32, style: .continuous)
        Button(action: action) {
            HStack(spacing: metrics.space(5)) {
                Image(systemName: symbol).font(.system(size: metrics.icon(13) * min(1.2, metrics.text), weight: .semibold))
                    .symbolEffect(.bounce, value: bounces)
                    .scaleEffect(isHovering && !reduceMotion ? 1.14 : 1)
                if let title { Text(title).font(metrics.font(.callout).weight(.semibold)) }
            }
            .foregroundStyle(isOn || isHovering ? color : .white.opacity(0.78))
            .padding(.horizontal, title == nil ? 0 : metrics.space(10))
            .frame(minWidth: side, minHeight: side)
            .background(isOn ? color.opacity(0.17) : .white.opacity(isHovering ? 0.1 : title == nil ? 0 : 0.07), in: shape)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize().help(help).accessibilityLabel(help).accessibilityAddTraits(isOn ? .isSelected : [])
        .onHover { inside in
            isHovering = inside
            if inside, !reduceMotion { bounces += 1 }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.68), value: isHovering)
    }
}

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
