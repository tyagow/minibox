import AppKit
import Observation
import SwiftUI

// MARK: - The one Expandir

/// The one "Expandir" of every visual, in the Radar and in the Chat: an icon-only circle at the visual's top right corner
/// that opens the large viewer (`MiniBoxVisualViewer`). A double click on the visual opens it too.
public struct MiniBoxExpandButton: View {
    /// The name on hover. Tests read it to count the controls of a visual.
    public static let tooltip = "Expandir · tela cheia"
    public static let symbol = "arrow.up.backward.and.arrow.down.forward"
    @Environment(\.miniboxScale) private var scale
    @Environment(\.miniboxIsGlassShell) private var isGlass
    private let action: () -> Void

    public init(action: @escaping () -> Void) { self.action = action }

    public var body: some View {
        let neutral = MiniBoxTheme.actionToken(for: .secondary)
        let side = scale.controlHeight(30)
        Button(action: action) {
            Image(systemName: Self.symbol).font(scale.iconFont(13, weight: .semibold))
                .frame(width: side, height: side)
                .foregroundStyle(neutral.foregroundColor)
                .background((isGlass ? Color.white.opacity(0.05) : MiniBoxTheme.Obsidian.elevated).opacity(0.92), in: Circle())
                .overlay { Circle().strokeBorder(neutral.borderColor) }
                .miniBoxFocusRing(cornerRadius: side / 2)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: Self.tooltip, shortcut: "duplo clique", side: .bottom)
        .accessibilityLabel("Expandir o visual em tela cheia")
    }
}

// MARK: - Zoom

/// What the viewer's − % + and Ajustar, ⌘+ ⌘− ⌘0 and a pinch drive. The Radar's option and a picture use
/// `MiniBoxVisualZoomModel` (free zoom and pan); a diagram and a page use `MiniBoxViewerStepZoom` (steps from the fit).
@MainActor public protocol MiniBoxViewerZoomControl: AnyObject {
    var percentLabel: String { get }
    var canZoomIn: Bool { get }
    var canZoomOut: Bool { get }
    var isFit: Bool { get }
    func stepIn()
    func stepOut()
    func fitToScreen()
    /// The % button: 100% (or back to fit when already there).
    func actualSize()
    /// A trackpad pinch step at a point of the workspace, when there is one.
    func pinch(by magnification: CGFloat, at point: CGPoint?)
}

extension MiniBoxVisualZoomModel: MiniBoxViewerZoomControl {
    public func stepIn() { zoomIn(anchor: nil) }
    public func stepOut() { zoomOut(anchor: nil) }
    public func fitToScreen() { fit() }
    public func actualSize() { set(1) }
    public func pinch(by magnification: CGFloat, at point: CGPoint?) { magnify(by: magnification, anchor: point) }
}

/// The zoom of a drawing that lays itself out again at every size (a diagram, a page): 100% is the size that fits the
/// screen, and the steps go from 25% to 800% of it.
@MainActor @Observable
public final class MiniBoxViewerStepZoom: MiniBoxViewerZoomControl {
    public var level: CGFloat = 1

    /// The level the content shows now. A page applies the level a moment after it changes and zooms itself on a
    /// pinch: it reports every scale it applies with `contentApplied`, and that scale becomes the level. So the
    /// percent is always the page's own zoom, rounded only for display (W16N).
    @ObservationIgnored public private(set) var appliedLevel: CGFloat = 1

    public init(level: CGFloat = 1) {
        self.level = MiniBoxVisualZoomMath.clamp(level)
        appliedLevel = self.level
    }

    /// The point of the content, in its own top-left points, that the pending level keeps still: where a pinch or a
    /// ⌘-scroll happened. Nil keeps the middle still, as ⌘+ ⌘− ⌘0 and the bar's buttons do for a picture (W16T).
    @ObservationIgnored public private(set) var pendingAnchor: CGPoint?

    /// The level the content still has to apply, nil when it shows it already.
    public var pendingLevel: CGFloat? { level == appliedLevel ? nil : level }

    /// The content applied `scale` (the viewer's level, or its own pinch). The level follows it exactly.
    public func contentApplied(_ scale: CGFloat) {
        let applied = MiniBoxVisualZoomMath.clamp(scale)
        appliedLevel = applied
        pendingAnchor = nil
        if level != applied { level = applied }
    }

    public var percentLabel: String { "\(Int((level * 100).rounded()))%" }
    public var canZoomIn: Bool { level < MiniBoxVisualZoomMath.maxScale - 0.001 }
    public var canZoomOut: Bool { level > MiniBoxVisualZoomMath.minScale + 0.001 }
    public var isFit: Bool { abs(level - 1) < 0.001 }

    public func stepIn() { change(to: MiniBoxVisualZoomMath.zoomIn(from: level), anchor: nil) }
    public func stepOut() { change(to: MiniBoxVisualZoomMath.zoomOut(from: level), anchor: nil) }
    public func fitToScreen() { change(to: 1, anchor: nil) }
    /// At fit, the % button doubles the drawing; anywhere else it goes back to fit.
    public func actualSize() { change(to: isFit ? 2 : 1, anchor: nil) }
    /// A pinch step, the same factor and clamp as a picture's (`MiniBoxVisualZoomModel.magnify`), kept still at `point`.
    public func pinch(by magnification: CGFloat, at point: CGPoint?) {
        change(to: MiniBoxVisualZoomMath.clamp(level * (1 + magnification)), anchor: point)
    }

    private func change(to newLevel: CGFloat, anchor: CGPoint?) {
        pendingAnchor = anchor
        level = newLevel
    }
}

// MARK: - Items

/// A button of the viewer's bar besides zoom and close (Copiar a imagem, Copiar o código).
public struct MiniBoxViewerAction: Identifiable {
    public let id: String
    public let symbol: String
    public let title: String
    public let action: @MainActor () -> Void

    public init(id: String, symbol: String, title: String, action: @escaping @MainActor () -> Void) {
        self.id = id
        self.symbol = symbol
        self.title = title
        self.action = action
    }
}

/// One visual the viewer can show: a picture, a diagram, a page. The owner builds the content; the viewer gives it the
/// whole screen, the zoom bar and the keys. Several items are stepped with ← →, like the Radar's options.
public struct MiniBoxViewerItem: Identifiable {
    /// What a pinch and a scroll do over the content.
    public enum Pointer: Equatable, Sendable {
        /// The viewer zooms on a pinch and pans on a scroll (a picture).
        case zoomAndPan
        /// The viewer zooms on a pinch; a scroll goes to the content, which scrolls itself (a diagram).
        case zoomOnly
        /// The content keeps every pinch and scroll (a web page has its own).
        case content
    }

    public enum Kind: String, Equatable, Sendable {
        case image, diagram, page
    }

    public let id: String
    public let kind: Kind
    public let title: String
    /// One word for what it is: "Imagem", "Diagrama", "Página", "SVG".
    public let badge: String
    public let pointer: Pointer
    public let actions: [MiniBoxViewerAction]
    /// What "Perguntar sobre isto" sends to the conversation about this visual. Nil hides the button.
    public let question: String?
    /// The text source "Ver código" shows in place of the drawing (a diagram's Mermaid). Nil hides the toggle.
    public let code: String?
    let makeZoom: @MainActor () -> any MiniBoxViewerZoomControl
    let content: @MainActor (any MiniBoxViewerZoomControl) -> AnyView

    public init(id: String, kind: Kind, title: String, badge: String, pointer: Pointer, actions: [MiniBoxViewerAction] = [],
                question: String? = nil, code: String? = nil,
                makeZoom: @escaping @MainActor () -> any MiniBoxViewerZoomControl,
                content: @escaping @MainActor (any MiniBoxViewerZoomControl) -> AnyView) {
        self.id = id
        self.kind = kind
        self.title = title
        self.badge = badge
        self.pointer = pointer
        self.actions = actions
        self.question = question
        self.code = code
        self.makeZoom = makeZoom
        self.content = content
    }

    /// A picture: free zoom from 25% to 800% around the pointer, pan by drag or scroll, double click 100% / fit.
    /// 100% is one pixel of the picture on one pixel of a Retina screen; the fit grows a small picture to at most
    /// 2 points per pixel, so it never turns into a blur.
    @MainActor public static func image(_ image: NSImage, id: String, title: String, accent: Color,
                                        question: String? = nil) -> MiniBoxViewerItem {
        let pixels = pixelSize(of: image)
        let content = CGSize(width: max(1, pixels.width / 2), height: max(1, pixels.height / 2))
        return MiniBoxViewerItem(
            id: id, kind: .image, title: title, badge: "Imagem", pointer: .zoomAndPan,
            actions: [MiniBoxViewerAction(id: "copy-image", symbol: "doc.on.doc", title: "Copiar a imagem") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([image])
                ToastHUD.shared.show(title: "Imagem copiada", symbolName: "photo", accent: accent)
            }],
            question: question,
            makeZoom: {
                let model = MiniBoxVisualZoomModel()
                model.maxFitScale = 4
                return model
            },
            content: { zoom in
                AnyView(MiniBoxViewerImageCanvas(image: image, content: content, zoom: zoom as? MiniBoxVisualZoomModel ?? MiniBoxVisualZoomModel()))
            })
    }

    /// The largest bitmap in the image, in pixels. An image without one (a PDF) reports its size at the screen scale.
    public static func pixelSize(of image: NSImage) -> CGSize {
        let bitmaps = image.representations.filter { $0.pixelsWide > 0 && $0.pixelsHigh > 0 }
        guard let best = bitmaps.max(by: { $0.pixelsWide * $0.pixelsHigh < $1.pixelsWide * $1.pixelsHigh }) else {
            return CGSize(width: image.size.width * 2, height: image.size.height * 2)
        }
        return CGSize(width: best.pixelsWide, height: best.pixelsHigh)
    }
}

/// A picture in the viewer: centered, moved by its pan, clipped to the screen.
struct MiniBoxViewerImageCanvas: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let image: NSImage
    let content: CGSize
    let zoom: MiniBoxVisualZoomModel

    var body: some View {
        GeometryReader { proxy in
            let available = proxy.size
            let scale = zoom.effectiveScale
            let size = CGSize(width: content.width * scale, height: content.height * scale)
            let origin = MiniBoxVisualZoomMath.origin(content: content, scale: scale, pan: zoom.pan, container: available)
            ZStack(alignment: .topLeading) {
                Color.clear
                Image(nsImage: image).resizable().interpolation(scale > 2 ? .none : .high)
                    .frame(width: size.width, height: size.height)
                    .offset(x: origin.x, y: origin.y)
                    .accessibilityLabel("Imagem")
            }
            .frame(width: available.width, height: available.height, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 4)
                .onChanged { zoom.dragChanged($0.translation) }
                .onEnded { _ in zoom.dragEnded() })
            .onTapGesture(count: 2, coordinateSpace: .local) { location in
                withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) { zoom.toggleActualSize(anchor: location) }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { zoom.workspaceFrame = $0 }
            .onChange(of: available, initial: true) { _, newSize in zoom.layout(container: newSize, content: content) }
        }
    }
}

// MARK: - The viewer's page

/// The items of one open viewer and the one on screen.
@MainActor @Observable
final class MiniBoxViewerSession {
    let items: [MiniBoxViewerItem]
    private(set) var index: Int
    private(set) var zoom: any MiniBoxViewerZoomControl
    /// The conversation's ask, when the owner gave one: "Perguntar sobre isto" sends the item's question with it.
    let ask: (@MainActor (String) -> Void)?
    /// "Ver código": the item's source in place of the drawing. Each item opens on its drawing.
    var showsCode = false

    init(items: [MiniBoxViewerItem], index: Int, ask: (@MainActor (String) -> Void)? = nil) {
        self.items = items
        self.ask = ask
        let start = items.indices.contains(index) ? index : 0
        self.index = start
        self.zoom = items.isEmpty ? MiniBoxViewerStepZoom() : items[start].makeZoom()
    }

    var item: MiniBoxViewerItem? { items.indices.contains(index) ? items[index] : nil }

    /// The question "Perguntar sobre isto" sends about the item on screen, nil when there is no ask or no question.
    var question: String? { ask == nil ? nil : item?.question }

    /// Shows another item at its own fit. False when there is none that way.
    @discardableResult
    func step(_ delta: Int) -> Bool {
        let next = index + delta
        guard items.indices.contains(next) else { return false }
        show(next)
        return true
    }

    func show(_ next: Int) {
        guard items.indices.contains(next), next != index else { return }
        index = next
        zoom = items[next].makeZoom()
        showsCode = false
    }
}

/// The viewer of Chat visuals: one bar (what it is, its place among the others, zoom, its actions, close) over the
/// content at the whole screen.
struct MiniBoxViewerPage: View {
    @Environment(\.miniboxScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let session: MiniBoxViewerSession
    let accent: Color
    /// Sends the item's question to the conversation (the viewer closes, the Chat's field takes the keyboard).
    var onAsk: (String) -> Void = { _ in }
    let onClose: () -> Void

    private let neutral = MiniBoxTheme.actionToken(for: .secondary)
    private let positive = MiniBoxTheme.actionToken(for: .positive)
    private var motion: Animation? { reduceMotion ? nil : MiniBoxTheme.Motion.settle }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Divider()
            if let item = session.item {
                content(item)
                    .id(item.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(MiniBoxTheme.Obsidian.canvas)
                    .transition(.opacity)
            }
        }
        .background(MiniBoxTheme.Obsidian.elevated)
        .clipShape(RoundedRectangle(cornerRadius: scale.corner(MiniBoxTheme.Radius.panel), style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: scale.corner(MiniBoxTheme.Radius.panel), style: .continuous).strokeBorder(neutral.borderColor).allowsHitTesting(false) }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(neutral.foregroundColor)
        .buttonStyle(.plain)
        .animation(motion, value: session.index)
    }

    @ViewBuilder private func content(_ item: MiniBoxViewerItem) -> some View {
        if session.showsCode, let code = item.code {
            MiniBoxViewerCode(code: code)
        } else {
            item.content(session.zoom)
        }
    }

    private var bar: some View {
        HStack(spacing: scale.space(8)) {
            if let item = session.item {
                Text(item.badge).font(scale.font(.caption).weight(.semibold)).foregroundStyle(accent)
                    .padding(.horizontal, scale.space(9)).frame(height: scale.controlHeight(26))
                    .background(accent.opacity(0.14), in: Capsule()).fixedSize()
                Text(item.title).font(scale.font(.headline)).foregroundStyle(MiniBoxTheme.Obsidian.ink).lineLimit(1)
            }
            Spacer(minLength: scale.space(8))
            if session.items.count > 1 {
                HStack(spacing: 0) {
                    tool("Anterior", "chevron.left", shortcut: "←") { withAnimation(motion) { _ = session.step(-1) } }
                        .disabled(session.index == 0)
                    Text("\(session.index + 1) de \(session.items.count)").font(scale.font(.caption)).monospacedDigit()
                        .foregroundStyle(MiniBoxTheme.Obsidian.muted).fixedSize().padding(.horizontal, scale.space(4))
                    tool("Próximo", "chevron.right", shortcut: "→") { withAnimation(motion) { _ = session.step(1) } }
                        .disabled(session.index + 1 == session.items.count)
                }
            }
            zoomControls(session.zoom)
            if let item = session.item { itemTools(item) }
            tool("Fechar", "xmark", shortcut: "Esc", action: onClose)
        }
        .font(scale.font(11.5, weight: .semibold))
        .padding(.horizontal, scale.space(10)).padding(.vertical, scale.space(8))
        .miniBoxWindowDragHandle()
    }

    /// "Ver código" beside the copy of the code, the item's other actions, then "Perguntar sobre isto".
    @ViewBuilder private func itemTools(_ item: MiniBoxViewerItem) -> some View {
        if item.code != nil {
            let shows = session.showsCode
            tool(shows ? Self.hideCodeTitle : Self.showCodeTitle, Self.codeSymbol, active: shows) {
                withAnimation(motion) { session.showsCode.toggle() }
            }
        }
        ForEach(item.actions) { action in tool(action.title, action.symbol, action: action.action) }
        if let question = session.question {
            tool(Self.askTitle, Self.askSymbol) { onAsk(question) }
        }
    }

    static let showCodeTitle = "Ver código"
    static let hideCodeTitle = "Ver o desenho"
    static let codeSymbol = "chevron.left.forwardslash.chevron.right"
    static let askTitle = "Perguntar sobre isto"
    static let askSymbol = "bubble.left.and.text.bubble.right"

    private func zoomControls(_ zoom: any MiniBoxViewerZoomControl) -> some View {
        let motion = self.motion
        return HStack(spacing: 0) {
            tool("Diminuir", "minus.magnifyingglass", shortcut: "⌘−") { withAnimation(motion) { zoom.stepOut() } }
                .disabled(!zoom.canZoomOut)
            Button { withAnimation(motion) { zoom.actualSize() } } label: {
                Text(zoom.percentLabel).monospacedDigit()
                    .frame(minWidth: scale.controlHeight(52), minHeight: scale.controlHeight(30))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .miniBoxIconLabel(name: "Tamanho real (100%)", shortcut: "duplo clique", side: .bottom)
            .accessibilityLabel("Zoom \(zoom.percentLabel)")
            tool("Aumentar", "plus.magnifyingglass", shortcut: "⌘+") { withAnimation(motion) { zoom.stepIn() } }
                .disabled(!zoom.canZoomIn)
            tool("Ajustar à tela", "arrow.down.right.and.arrow.up.left", active: zoom.isFit, shortcut: "⌘0") {
                withAnimation(motion) { zoom.fitToScreen() }
            }
        }
        .background(MiniBoxTheme.Obsidian.canvas, in: Capsule())
    }

    private func tool(_ title: String, _ symbol: String, active: Bool = false, shortcut: String? = nil,
                      action: @escaping () -> Void) -> some View {
        let height = scale.controlHeight(30)
        return Button(action: action) {
            Image(systemName: symbol).font(scale.iconFont(13, weight: .medium))
                .frame(width: scale.controlHeight(34), height: height)
                .foregroundStyle(active ? positive.foregroundColor : neutral.foregroundColor)
                .background(active ? positive.backgroundColor : Color.clear, in: Capsule())
                .miniBoxFocusRing(cornerRadius: height / 2)
                .contentShape(Capsule())
        }
        .miniBoxIconLabel(name: title, shortcut: shortcut, side: .bottom).accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// A visual's text source in the viewer ("Ver código"): monospaced, selectable, scrolled both ways.
struct MiniBoxViewerCode: View {
    @Environment(\.miniboxScale) private var scale
    let code: String

    var body: some View {
        ScrollView([.horizontal, .vertical]) { text }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityLabel("Código do visual")
    }

    private var text: some View {
        Text(verbatim: code)
            // A whole screen to read on: larger than the thread's 11.5 pt code.
            .font(scale.font(14, design: .monospaced))
            .foregroundStyle(MiniBoxTheme.Obsidian.ink)
            .lineSpacing(4)
            .textSelection(.enabled)
            .fixedSize(horizontal: true, vertical: true)
            .padding(scale.space(20))
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
