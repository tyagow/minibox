import MiniBoxCore
import SwiftUI

/// Chat is violet everywhere: the rail, the selected row, the question bubble.
let prismAccent = Color(red: 0.733, green: 0.667, blue: 1)

enum ChatStyle {
    static let canvas = Color(red: 0.043, green: 0.051, blue: 0.071)
    static let panel = Color(red: 0.063, green: 0.071, blue: 0.098)
    static let control = Color(red: 0.102, green: 0.118, blue: 0.157)
    /// Dark text on the light violet: 9:1.
    static let ink = Color(red: 0.027, green: 0.063, blue: 0.075)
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
