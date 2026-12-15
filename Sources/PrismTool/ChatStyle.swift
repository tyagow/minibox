import MiniBoxCore
import SwiftUI

/// Chat is violet everywhere: the rail, the selected row, the question bubble.
let prismAccent = MiniBoxTheme.PlaceAccent.chat.color

enum ChatStyle {
    // The Obsidian values themselves, not copies: one change in MiniBoxTheme reaches the Chat.
    static let voidSRGB = MiniBoxTheme.Obsidian.RGB.void
    static let canvasSRGB = MiniBoxTheme.Obsidian.RGB.canvas
    static let elevatedSRGB = MiniBoxTheme.Obsidian.RGB.elevated
    static let raisedSRGB = MiniBoxTheme.Obsidian.RGB.raised
    static let inkSRGB = MiniBoxTheme.Obsidian.RGB.ink
    static let mutedSRGB = MiniBoxTheme.Obsidian.RGB.muted
    static let faintSRGB = MiniBoxTheme.Obsidian.RGB.faint
    static let darkInkSRGB = MiniBoxTheme.Obsidian.RGB.darkInk

    static let void = voidSRGB.color
    static let canvas = MiniBoxTheme.Obsidian.canvas
    static let panel = MiniBoxTheme.Obsidian.glass
    /// The conversation list and the rail: a solid panel alone, a frosted column on the main window's glass.
    static let column = MiniBoxGlassAwareFill(solid: panel, glass: MiniBoxTheme.GlassShell.column)
    static let columnLine = MiniBoxGlassAwareFill(solid: MiniBoxTheme.Obsidian.line, glass: MiniBoxTheme.GlassShell.columnLine)
    /// The composer: a solid elevated card alone, a floating capsule of lighter glass on the main window.
    static let elevated = MiniBoxGlassAwareFill(solid: elevatedSRGB.color, glass: MiniBoxTheme.GlassShell.composer)
    static let raised = raisedSRGB.color
    /// A raised control inside the composer: solid alone, a lighter glass pill on the main window's glass.
    static let raisedOnGlass = MiniBoxGlassAwareFill(solid: raisedSRGB.color, glass: MiniBoxTheme.GlassShell.selected)
    static let control = MiniBoxTheme.Obsidian.raised
    static let hairline = MiniBoxTheme.Obsidian.line
    static let hover = MiniBoxTheme.Obsidian.hover
    static let specularTop = Color.white.opacity(0.09)
    static let specularBottom = Color.white.opacity(0.03)
    /// Dark text on bright accents (#071013): >9:1 on violet, amber, coral, and mint.
    static let ink = MiniBoxTheme.Obsidian.darkInk

    /// The conversation list, the rail and the drawer: one rounded glass column with the same rows in each.
    /// Every number is a token, so the list, the rail and the drawer cannot drift apart (docs/DESIGN_SYSTEM.md §6.1).
    enum Sidebar {
        /// The column: a floating panel, never a square strip against the window edge.
        static let radius = MiniBoxTheme.Radius.panel
        /// A two-line row (title and detail).
        static let rowRadius = MiniBoxTheme.Radius.card
        /// Height of a two-line row at 1.0×: two lines of text and a 4 pt margin above and below.
        static let rowHeight: CGFloat = 44
        /// Space between the column and the window edges.
        static let margin = MiniBoxTheme.Space.s3
        /// Space between the column edge and a row, a field or a tool.
        static let inset = MiniBoxTheme.Space.s2
        /// Space between a row edge and its text. Column inset + text inset = 20 pt, the same for rows, headers and the field.
        static let textInset = MiniBoxTheme.Space.s3
        /// Row title, row detail and group header.
        static let title = MiniBoxTheme.Obsidian.ink
        static let detail = MiniBoxTheme.Obsidian.muted
        static let header = MiniBoxTheme.Obsidian.faint
        /// The selected row: an accent wash of 20% (docs/DESIGN_SYSTEM.md §6, Row).
        static let selectedOpacity = 0.2
        /// The same values as sRGB, for the contrast tests.
        static let inks: [(name: String, color: MiniBoxTheme.SRGB)] = [
            ("title", MiniBoxTheme.Obsidian.RGB.ink), ("detail", MiniBoxTheme.Obsidian.RGB.muted), ("header", MiniBoxTheme.Obsidian.RGB.faint)
        ]
    }
}

extension ChatStyle {
    /// The conversation: one centered reading column at every window width. A question is a bubble on the right and its
    /// answer is plain text under it, the standard chat pattern. Nothing ever puts a question beside its answer.
    enum Thread {
        /// The reading column at 1.0× text: about 80 characters of body text per line.
        static let width: CGFloat = 720
        /// Space between two turns.
        static let turnGap = MiniBoxTheme.Space.s6
        /// Space between a question and its answer, and between the parts of an answer.
        static let answerGap = MiniBoxTheme.Space.s3
        /// The question bubble keeps at least this much room on its left, so it reads as the user's side.
        static let bubbleIndent: CGFloat = 96
        /// Inside the page: space between its edge and the text.
        static let pageInset = MiniBoxTheme.Space.s5
        /// Outside the page: the least space between the page and the edges around it (the list, the window). The source
        /// card and the composer keep the same margin, so the three share both edges at every window width.
        static let pageMargin = MiniBoxTheme.Space.s4
        /// Above the page, under the window bar, and between the page and the composer.
        static let pageGap = MiniBoxTheme.Space.s3
        /// The tallest a picture of the conversation reads in the thread, before "Expandir" (W16J: never a thumbnail).
        static let pictureHeight: CGFloat = 400

        /// The width of the reading column. The same at every window width: a wide window gets margins, not a second column.
        static func readingWidth(text: CGFloat) -> CGFloat { (width * text).rounded() }
    }
}

/// Popover glass for a panel that floats over the conversation (the drawer, the model switcher). The opaque floor
/// under the 96% glass keeps answer text from ghosting through the panel's rows.
struct ChatFloatingGlass: View {
    var body: some View {
        ZStack {
            MiniBoxTheme.VetoGlass.popoverStops[1].color
            MiniBoxGlassBackdrop(.popover, blurs: false)
        }
    }
}

/// The surface of the list, the rail and the drawer: the frosted column in a rounded panel with the card rim.
/// `floats` is the drawer over the conversation: it takes the floating glass, so no text mixes under it.
struct ChatSidebarSurface: ViewModifier {
    @Environment(\.miniboxScale) private var metrics
    var floats = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(ChatStyle.Sidebar.radius), style: .continuous)
        content
            .background {
                if floats {
                    ChatFloatingGlass()
                } else {
                    Rectangle().fill(ChatStyle.column)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75).allowsHitTesting(false))
    }
}

extension View {
    func chatSidebarSurface(floats: Bool = false) -> some View { modifier(ChatSidebarSurface(floats: floats)) }
}

/// Pressed feedback for plain icon and row buttons: a short dip in opacity, no movement under Reduce Motion.
struct ChatPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: configuration.isPressed)
    }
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

    var helpText: String { isSuggested ? "Usar \(title)?" : title }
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
    private var symbolSize: CGFloat { (iconSize <= 24 ? 12 : 13) * min(1.15, metrics.text) }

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
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: hovered)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: groups.joined().filter(\.isOn).map(\.id))
    }

    private func button(_ item: ChatActionItem, groupIndex: Int) -> some View {
        let isHot = hovered == item.id && !item.isDisabled
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        let activeInk = item.calmWhenOn ? MiniBoxTheme.Obsidian.ink : item.color
        let foreground: Color = {
            if item.isOn { return activeInk }
            if isHot { return MiniBoxTheme.Obsidian.ink }
            if item.isSuggested { return item.color }
            return restingForeground
        }()

        return Button(action: item.action) {
            Image(systemName: item.symbol)
                .font(metrics.iconFont(symbolSize, weight: .medium))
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
                .miniBoxFocusRing(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control))
                .contentShape(shape)
        }
        .buttonStyle(ChatPressStyle())
        .disabled(item.isDisabled)
        .opacity(item.isDisabled ? 0.38 : 1)
        .miniBoxIconLabel(name: item.helpText, shortcut: item.hint)
        .accessibilityHint(item.hint)
        .accessibilityAddTraits(item.isOn ? .isSelected : [])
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
                    .font(metrics.iconFont(9.5, weight: .semibold))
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
            .miniBoxFocusRing(cornerRadius: metrics.controlHeight(26) / 2)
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
            .padding(.horizontal, metrics.space(12)).frame(minHeight: metrics.controlHeight(30))
            .background(prismAccent.opacity(configuration.isPressed ? 0.8 : 1),
                        in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous))
            .miniBoxFocusRing(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control))
            .contentShape(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous))
    }
}

struct ChatActionButton: ButtonStyle {
    @Environment(\.miniboxScale) private var metrics
    var role = MiniBoxTheme.ActionRole.secondary
    func makeBody(configuration: Configuration) -> some View {
        let token = MiniBoxTheme.actionToken(for: role)
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        configuration.label
            .font(metrics.font(.callout).weight(.semibold)).foregroundStyle(token.foregroundColor).lineLimit(1)
            .padding(.horizontal, metrics.space(12)).frame(minHeight: metrics.controlHeight(30))
            .background(token.backgroundColor.opacity(configuration.isPressed ? 0.75 : 1), in: shape)
            .overlay(shape.strokeBorder(token.borderColor))
            .miniBoxFocusRing(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control))
            .contentShape(shape)
    }
}

/// An icon that moves under the pointer. Its name comes as a tooltip, or beside it with `title`.
struct ChatIconButton: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let symbol: String
    private let help: String
    private let shortcut: String?
    private let title: String?
    private let color: Color
    private let isOn: Bool
    private let action: () -> Void
    @State private var isHovering = false
    @State private var bounces = 0

    init(_ symbol: String, _ help: String, shortcut: String? = nil, title: String? = nil, color: Color = prismAccent, isOn: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.shortcut = shortcut
        self.title = title
        self.color = color
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        let side = metrics.controlHeight(30)
        let shape = RoundedRectangle(cornerRadius: side * 0.32, style: .continuous)
        Button(action: action) {
            HStack(spacing: metrics.space(4)) {
                Image(systemName: symbol).font(metrics.iconFont(13 * min(1.2, metrics.text), weight: .semibold))
                    .symbolEffect(.bounce, value: bounces)
                    .scaleEffect(isHovering && !reduceMotion ? 1.14 : 1)
                if let title { Text(title).font(metrics.font(.callout).weight(.semibold)) }
            }
            .foregroundStyle(isOn || isHovering ? color : MiniBoxTheme.Obsidian.muted)
            .padding(.horizontal, title == nil ? 0 : metrics.space(12))
            .frame(minWidth: side, minHeight: side)
            .background(isOn ? color.opacity(0.17) : isHovering ? MiniBoxTheme.Obsidian.lineStrong : title == nil ? .clear : MiniBoxTheme.Obsidian.pressed, in: shape)
            .miniBoxFocusRing(cornerRadius: side * 0.32)
            .contentShape(shape)
        }
        .buttonStyle(ChatPressStyle()).fixedSize()
        .miniBoxIconLabel(name: help, shortcut: shortcut, side: .bottom)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .onHover { inside in
            isHovering = inside
            if inside, !reduceMotion { bounces += 1 }
        }
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: isHovering)
    }
}

extension PrismChatMode {
    /// Each mode has one light color. The dock, the field border and the send button share it, and the Center's tools
    /// that open the Chat wear the same four (CenterActions), so one tool has one color everywhere.
    public var color: Color {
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
