import AppKit
import MiniBoxCore
import SwiftUI

// MARK: - Keys

/// What a key does in the Estúdio when no text field has focus.
public enum ImageStudioKeyCommand: Equatable, Sendable {
    case tool(ImageStudioTool)
    case undo, redo
    case panBegin, panEnd
    case cancelLasso

    /// `characters` ignores modifiers (`charactersIgnoringModifiers`); space comes as " ".
    public static func command(characters: String, command: Bool, shift: Bool, option: Bool, control: Bool,
                               isKeyUp: Bool, isRepeat: Bool) -> ImageStudioKeyCommand? {
        if characters == " " {
            guard !command, !option, !control else { return nil }
            if isKeyUp { return .panEnd }
            return isRepeat ? nil : .panBegin
        }
        guard !isKeyUp else { return nil }
        if command, !option, !control, characters.lowercased() == "z" { return shift ? .redo : .undo }
        if characters == "\u{1b}", !command { return .cancelLasso }
        guard !command, !option, !control, !isRepeat, let tool = ImageStudioTool.forKey(characters) else { return nil }
        return .tool(tool)
    }
}

/// Reads the Estúdio's keys and the scroll wheel over the picture, in its own window, while no text is being typed.
struct ImageStudioKeyCatcher: NSViewRepresentable {
    let onCommand: @MainActor (ImageStudioKeyCommand) -> Bool
    let onScroll: @MainActor (CGSize) -> Bool
    /// A pinch or a ⌘-scroll over the view: the zoom factor and the point under the pointer (top-left, view points).
    var onZoom: @MainActor (CGFloat, CGPoint) -> Bool = { _, _ in false }
    /// A double click over the view, at its point (top-left, view points).
    var onDoubleClick: @MainActor (CGPoint) -> Bool = { _ in false }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onCommand = onCommand
        context.coordinator.onScroll = onScroll
        context.coordinator.onZoom = onZoom
        context.coordinator.onDoubleClick = onDoubleClick
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.detach() }

    func makeCoordinator() -> Coordinator { Coordinator(onCommand: onCommand, onScroll: onScroll) }

    @MainActor final class Coordinator {
        var onCommand: @MainActor (ImageStudioKeyCommand) -> Bool
        var onScroll: @MainActor (CGSize) -> Bool
        var onZoom: @MainActor (CGFloat, CGPoint) -> Bool = { _, _ in false }
        var onDoubleClick: @MainActor (CGPoint) -> Bool = { _ in false }
        private weak var view: NSView?
        private var monitor: Any?

        init(onCommand: @escaping @MainActor (ImageStudioKeyCommand) -> Bool, onScroll: @escaping @MainActor (CGSize) -> Bool) {
            self.onCommand = onCommand
            self.onScroll = onScroll
        }

        func attach(to view: NSView) {
            self.view = view
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .scrollWheel, .magnify, .leftMouseDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) ?? false } ? nil : event
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// The event's point in the view, top-left, or nil when it is outside the view.
        private func point(_ event: NSEvent, in view: NSView) -> CGPoint? {
            let local = view.convert(event.locationInWindow, from: nil)
            guard view.bounds.contains(local) else { return nil }
            return CGPoint(x: local.x, y: view.isFlipped ? local.y : view.bounds.height - local.y)
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let view, let window = view.window, event.window === window else { return false }
            switch event.type {
            case .scrollWheel:
                guard let point = point(event, in: view) else { return false }
                if event.modifierFlags.contains(.command) {
                    let factor = MiniBoxVisualZoomMath.scrollMagnification(deltaY: event.scrollingDeltaY,
                                                                           precise: event.hasPreciseScrollingDeltas)
                    return onZoom(factor, point)
                }
                return onScroll(CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
            case .magnify:
                guard let point = point(event, in: view) else { return false }
                return onZoom(1 + event.magnification, point)
            case .leftMouseDown:
                // The click itself goes on to the picture; the second one of a pair also toggles the zoom.
                guard event.clickCount == 2, let point = point(event, in: view) else { return false }
                _ = onDoubleClick(point)
                return false
            default:
                break
            }
            // A field or a text view with focus keeps its keys.
            if window.firstResponder is NSText || window.firstResponder is NSTextView { return false }
            let flags = event.modifierFlags
            guard let command = ImageStudioKeyCommand.command(
                characters: event.charactersIgnoringModifiers ?? "", command: flags.contains(.command), shift: flags.contains(.shift),
                option: flags.contains(.option), control: flags.contains(.control), isKeyUp: event.type == .keyUp,
                isRepeat: event.type == .keyDown && event.isARepeat) else { return false }
            return onCommand(command)
        }
    }
}

// MARK: - State: tools and keys

extension ChatImageStudioState {
    /// Picks a tool. The brushes turn on painting, Recortar opens the crop, and leaving it closes the crop.
    public func selectTool(_ tool: ImageStudioTool) {
        guard selectedVersion != nil || tool == .select else { return }
        if pro.tool == .crop, tool != .crop { cancelCrop() }
        pro.tool = tool
        pro.lassoPoints = []
        isMaskBrushActive = tool == .brush || tool == .erase
        if tool == .crop {
            beginCrop()
        } else if tool.editsSelection {
            pro.inspectorTab = .selection
            isComparingBeforeAfter = false
            pro.isSideBySide = false
        }
    }

    /// Runs a key command. Returns false when the key is not the Estúdio's, so it goes on to the window.
    @discardableResult
    public func perform(_ command: ImageStudioKeyCommand) -> Bool {
        switch command {
        case .tool(let tool):
            guard selectedVersion != nil else { return false }
            selectTool(tool)
        case .undo:
            guard pro.canUndo else { return false }
            undo()
        case .redo:
            guard pro.canRedo else { return false }
            redo()
        case .panBegin:
            guard selectedVersion != nil else { return false }
            pro.isSpacePanning = true
        case .panEnd:
            guard pro.isSpacePanning else { return false }
            pro.isSpacePanning = false
        case .cancelLasso:
            guard !pro.lassoPoints.isEmpty else { return false }
            pro.lassoPoints = []
        }
        return true
    }

    /// Moves the zoomed picture, kept so an edge never comes inside the viewport.
    public func panBy(_ delta: CGSize, fit: CGSize, viewport: CGSize) {
        pro.pan = ImageStudioViewport.clampPan(CGSize(width: pro.pan.width + delta.width, height: pro.pan.height + delta.height),
                                               fit: fit, viewport: viewport, zoom: zoom)
    }

    /// A pinch step: the zoom grows by `factor` and the point under `anchor` stays under the pointer.
    public func zoom(by factor: CGFloat, at anchor: CGPoint, fit: CGSize, viewport: CGSize) {
        guard factor.isFinite, factor > 0 else { return }
        let next = ImageStudioViewport.zoom(to: zoom * factor, from: zoom, pan: pro.pan, anchor: anchor, fit: fit, viewport: viewport)
        pro.pan = next.pan
        zoom = next.zoom
    }

    /// Double click: fit ↔ real size, at the point clicked.
    public func toggleZoom(at anchor: CGPoint, fit: CGSize, viewport: CGSize, pixels: CGSize) {
        let target = ImageStudioViewport.toggled(zoom, actual: ImageStudioViewport.actualSize(pixels: pixels, fit: fit))
        if target == 1 {
            zoomToFit()
            return
        }
        let next = ImageStudioViewport.zoom(to: target, from: zoom, pan: pro.pan, anchor: anchor, fit: fit, viewport: viewport)
        pro.pan = next.pan
        zoom = next.zoom
    }
}

// MARK: - Tool rail (left)

/// The left rail: the six tools with their letters, then the one-click cut-out.
struct ImageStudioToolPalette: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var state: ChatImageStudioState

    var body: some View {
        VStack(spacing: 6) {
            ForEach(ImageStudioTool.allCases) { tool in
                StudioToolButton(symbol: tool.symbol, name: "\(tool.title) · \(tool.hint)", shortcut: tool.key, tooltipSide: .trailing,
                                 isOn: state.pro.tool == tool) {
                    withAnimation(StudioDusk.motion(reduceMotion)) { state.selectTool(tool) }
                }
                .overlay(alignment: .bottomTrailing) { keyBadge(tool.key) }
            }
            Rectangle().fill(StudioDusk.hairline).frame(width: 24, height: 1).padding(.vertical, 3)
            StudioToolButton(symbol: "person.and.background.dotted", name: "Remover fundo no Mac · PNG transparente",
                             tooltipSide: .trailing, isOn: false, tint: StudioDusk.green) {
                state.removeBackground()
            }
            .disabled(state.isApplyingEdit || state.pro.isFindingSubject)
            StudioToolButton(symbol: "person.crop.rectangle.badge.plus", name: "Selecionar o objeto principal", tooltipSide: .trailing) {
                state.selectSubject()
            }
            .disabled(state.pro.isFindingSubject)
        }
        .padding(.vertical, 8)
        .frame(width: ImageStudioCanvasLayout.railWidth)
        .studioGlass(Capsule(style: .circular))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ferramentas")
    }

    private func keyBadge(_ key: String) -> some View {
        Text(key)
            .font(.system(size: 8.5, weight: .bold, design: .rounded))
            .foregroundStyle(StudioDusk.faint)
            .padding(.horizontal, 3)
            .background(Capsule(style: .circular).fill(StudioDusk.insetSRGB.color))
            .offset(x: 2, y: 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Selection overlay

/// The selection on the picture: an accent tint inside and marching ants along the edge, the lasso while it is drawn.
struct ImageStudioSelectionOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tint: CGImage?
    let outline: CGImage?
    let lasso: [CGPoint]
    let size: CGSize

    var body: some View {
        ZStack {
            if let tint {
                StudioDusk.accent.opacity(0.30)
                    .mask(Image(decorative: tint, scale: 1).resizable().interpolation(.medium))
            }
            if let outline {
                TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion)) { context in
                    let phase = reduceMotion ? 0 : CGFloat(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)) * 12
                    Canvas { ctx, canvas in
                        ctx.fill(Path(CGRect(origin: .zero, size: canvas)), with: .color(StudioDusk.pearlInk))
                        // Diagonal stripes that slide: the ants.
                        var stripes = Path()
                        var x = -canvas.height - 12 + phase
                        while x < canvas.width + 12 {
                            stripes.move(to: CGPoint(x: x, y: 0))
                            stripes.addLine(to: CGPoint(x: x + canvas.height, y: canvas.height))
                            x += 12
                        }
                        ctx.stroke(stripes, with: .color(StudioDusk.pearl), lineWidth: 6)
                    }
                    .mask(Image(decorative: outline, scale: 1).resizable().interpolation(.none))
                }
            }
            if lasso.count > 1 {
                let path = Path { path in
                    path.addLines(lasso.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
                }
                path.stroke(StudioDusk.pearlInk, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                path.stroke(StudioDusk.pearl, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round, dash: [5, 4]))
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A light and dark checkerboard behind a picture with transparent parts.
struct ImageStudioCheckerboard: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(StudioDusk.panelTopSRGB.color))
            let cell: CGFloat = 12
            var squares = Path()
            var y: CGFloat = 0, row = 0
            while y < size.height {
                var x: CGFloat = row % 2 == 0 ? 0 : cell
                while x < size.width {
                    squares.addRect(CGRect(x: x, y: y, width: cell, height: cell))
                    x += cell * 2
                }
                y += cell
                row += 1
            }
            ctx.fill(squares, with: .color(StudioDusk.hover))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Inspector (right)

/// The inspector: Seleção, IA, Ajustes and Camadas. Every control says what it does; an action that cannot run says why.
struct ImageStudioInspector: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var state: ChatImageStudioState
    let session: PrismCardSession?
    var onConfigure: () -> Void = {}
    var onClose: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                // Four short words on one drawn segmented control of equal widths: read at a glance, no hover needed.
                MiniBoxSegmentedPicker("Painel", selection: Bindable(state.pro).inspectorTab, options: ImageStudioInspectorTab.allCases,
                                       fillsWidth: true, height: 30) { $0.title }
                if let onClose {
                    StudioIconButton(symbol: "xmark", name: "Fechar o painel", action: onClose)
                }
            }
            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 8)
            Rectangle().fill(StudioDusk.hairline).frame(height: 1)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    switch state.pro.inspectorTab {
                    case .selection: selectionTab
                    case .ai: aiTab
                    case .adjust: adjustTab
                    case .layers: layersTab
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Every text button here is a large drawn push button: 30 pt at 1.0×, growing with the text.
                .controlSize(.large)
            }
        }
        // Nothing inside may draw past the panel, over the picture or the rail.
        .clipShape(RoundedRectangle(cornerRadius: StudioDusk.panelRadius, style: .continuous))
        .studioPanel(radius: StudioDusk.panelRadius)
        .environment(\.isEnabled, !state.isGenerating || state.pro.inspectorTab == .layers)
    }

    // MARK: Seleção

    @ViewBuilder private var selectionTab: some View {
        let pro = state.pro
        HStack(alignment: .top, spacing: 8) {
            statusLine(symbol: pro.isFindingSubject ? "hourglass" : state.hasSelection ? "checkmark.circle.fill" : "circle.dashed",
                       title: pro.isFindingSubject ? "Procurando o objeto…" : state.selectionSummary ?? "Nada selecionado",
                       detail: pro.tool.editsSelection ? pro.tool.hint : "M seleção mágica · L laço · B pincel · E borracha")
            Spacer(minLength: 0)
            StudioIconButton(symbol: "xmark.circle", name: "Limpar a seleção", side: .leading) { state.clearSelection() }
                .disabled(!state.hasMask)
        }
        // One primary at a time: find the object while nothing is selected, then act on the selection.
        buttonGrid {
            Button("Objeto principal") { state.selectSubject() }
                .buttonStyle(Self.gridStyle(state.hasSelection ? .secondary : .primary))
                .disabled(pro.isFindingSubject)
            Button("Remover fundo") { state.removeBackground() }
                .buttonStyle(Self.gridStyle(.secondary))
                .disabled(state.isApplyingEdit)
        }
        if pro.tool == .magic {
            slider("Tolerância de cor", value: Bindable(pro).tolerance, range: 4...80, label: "\(Int(pro.tolerance))")
        }
        if pro.tool == .brush || pro.tool == .erase {
            slider("Tamanho do pincel", value: $state.maskBrushRadius, range: 4...120, label: "\(Int(state.maskBrushRadius)) pt")
            slider("Dureza", value: Bindable(pro).brushHardness, range: 0...1, label: "\(Int(pro.brushHardness * 100))%")
        }
        sectionTitle("Borda")
        buttonGrid {
            Button("Inverter") { state.invertSelection() }
                .buttonStyle(Self.gridStyle(.secondary))
            Button("Refinar") { state.refineSelection() }
                .buttonStyle(Self.gridStyle(.secondary))
                .disabled(!state.hasSelection)
        }
        slider("Suavizar", value: Bindable(pro).featherRadius, range: 1...40, label: "\(Int(pro.featherRadius)) px") {
            Button("Aplicar") { state.featherSelection() }
                .buttonStyle(.miniBoxSecondary)
                .disabled(!state.hasSelection)
        }
        slider("Expandir · contrair", value: Bindable(pro).expandAmount, range: 1...40, label: "\(Int(pro.expandAmount)) px") {
            StudioIconButton(symbol: "minus", name: "Contrair a seleção") { state.growSelection(false) }
                .disabled(!state.hasSelection)
            StudioIconButton(symbol: "plus", name: "Expandir a seleção") { state.growSelection(true) }
                .disabled(!state.hasSelection)
        }
        sectionTitle("Com a seleção")
        buttonGrid {
            Button("Ações de IA") { state.pro.inspectorTab = .ai }
                .buttonStyle(Self.gridStyle(state.hasSelection ? .primary : .secondary))
                .disabled(!state.hasMask)
            Button("Isolar") { Task { await state.isolateSelection() } }
                .buttonStyle(Self.gridStyle(.secondary))
                .disabled(!state.hasSelection || state.isApplyingEdit)
        }
    }

    // MARK: IA

    @ViewBuilder private var aiTab: some View {
        Text(state.hasMask ? "A seleção vai junto para Trocar e Apagar." : "Trocar e Apagar usam uma seleção: M, L ou B.")
            .font(metrics.font(11.5)).foregroundStyle(StudioDusk.faint)
        ForEach(ImageStudioAIAction.allCases) { action in
            aiRow(action)
        }
    }

    private func aiRow(_ action: ImageStudioAIAction) -> some View {
        let route = state.route(for: action)
        let blocker = state.blocker(for: action)
        let running = state.pro.runningAction == action
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Image(systemName: action.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(StudioDusk.accent)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(StudioDusk.accent.opacity(0.16)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(action.title).font(metrics.font(13, weight: .semibold)).foregroundStyle(StudioDusk.ink)
                    Text(action.detail).font(metrics.font(11)).foregroundStyle(StudioDusk.faint).lineLimit(2)
                }
                Spacer(minLength: 4)
                actionButton(action, route: route, blocker: blocker, running: running)
            }
            if action == .expand {
                MiniBoxSegmentedPicker("Proporção", selection: Bindable(state.pro).expandAspect,
                                       options: [ImageStudioCropAspect.sixteenNine, .nineSixteen, .square, .fourFive, .threeTwo],
                                       fillsWidth: true, height: 28) { $0.title }
            }
            if action == .relight {
                MiniBoxMenuPicker("Luz", selection: $state.light, options: ImageStudioLight.allCases) { $0.title }
                    .foregroundStyle(StudioDusk.muted)
            }
            routeLine(route)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous).fill(StudioDusk.ghost))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous)
            .strokeBorder(running ? StudioDusk.accent.opacity(0.6) : StudioDusk.hairline, lineWidth: 0.75))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(action.title)
    }

    @ViewBuilder
    private func actionButton(_ action: ImageStudioAIAction, route: ImageStudioAIRoute, blocker: String?, running: Bool) -> some View {
        if running {
            ProgressView().controlSize(.small).tint(StudioDusk.accent).frame(width: 30)
        } else if case .needsProvider(let suggested) = route {
            Button("Conectar \(suggested.provider.shortName)", action: onConfigure)
                .buttonStyle(.miniBoxSecondary)
        } else if action.needsSelection, !state.hasMask {
            Button("Selecionar") { state.selectTool(.magic) }
                .buttonStyle(.miniBoxSecondary)
        } else {
            // Six rows, six actions: all secondary, so no row shouts over the others.
            Button("Fazer") { state.runAIAction(action, session: session) }
                .buttonStyle(.miniBoxSecondary)
                .disabled(blocker != nil || state.isGenerating)
        }
    }

    @ViewBuilder private func routeLine(_ route: ImageStudioAIRoute) -> some View {
        switch route {
        case .ready(let model):
            HStack(spacing: 6) {
                Circle().fill(StudioDusk.green).frame(width: 6, height: 6)
                Text("\(ImageStudioCatalog.dialName(model)) · \(state.estimateNote(for: model))")
                    .font(metrics.font(11)).foregroundStyle(StudioDusk.muted).lineLimit(2)
            }
        case .needsProvider(let suggested):
            HStack(spacing: 6) {
                Circle().fill(StudioDusk.amber).frame(width: 6, height: 6)
                Text("Nenhum motor conectado faz isso. \(ImageStudioCatalog.dialName(suggested)) faz.")
                    .font(metrics.font(11)).foregroundStyle(StudioDusk.muted).lineLimit(2)
            }
        }
    }

    // MARK: Ajustes

    @ViewBuilder private var adjustTab: some View {
        sectionTitle("Recorte e giro")
        // Choosing a proportion starts the crop; none is chosen while no crop is open.
        MiniBoxSegmentedPicker("Recorte", selection: Binding<ImageStudioCropAspect?>(
            get: { state.cropRect != nil ? state.cropAspect : nil },
            set: { aspect in
                guard let aspect else { return }
                if state.cropRect == nil { state.selectTool(.crop) }
                state.setCropAspect(aspect)
            }), options: [ImageStudioCropAspect.square, .fourFive, .nineSixteen, .sixteenNine, .threeTwo].map(Optional.some),
            fillsWidth: true, height: 28) { $0?.title ?? "" }
        HStack(spacing: 6) {
            StudioIconButton(symbol: "rotate.left", name: "Girar 90° à esquerda") {
                Task { await state.applyLocalEdit(.rotate(clockwise: false)) }
            }
            StudioIconButton(symbol: "rotate.right", name: "Girar 90° à direita", shortcut: "⌘R") {
                Task { await state.applyLocalEdit(.rotate(clockwise: true)) }
            }
            StudioIconButton(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", name: "Espelhar na horizontal") {
                Task { await state.applyLocalEdit(.flip(horizontal: true)) }
            }
        }
        sectionTitle("Luz e cor")
        ForEach(ImageStudioAdjustments.Control.allCases) { control in
            slider(control.title, value: adjustmentBinding(control), range: control.range,
                   label: control.label(state.pro.adjustments[keyPath: control.keyPath]))
        }
        buttonGrid {
            Button("Redefinir") { state.resetAdjustments() }
                .buttonStyle(Self.gridStyle(.secondary))
                .disabled(state.pro.adjustments.isIdentity)
            Button("Nova versão") { Task { await state.applyAdjustments() } }
                .buttonStyle(Self.gridStyle(.primary))
                .disabled(state.pro.adjustments.isIdentity || state.isApplyingEdit)
        }
    }

    private func adjustmentBinding(_ control: ImageStudioAdjustments.Control) -> Binding<CGFloat> {
        Binding(get: { CGFloat(state.pro.adjustments[keyPath: control.keyPath]) },
                set: { value in
                    state.pro.adjustments[keyPath: control.keyPath] = Double(value)
                    state.refreshAdjustedPreview()
                })
    }

    // MARK: Camadas

    @ViewBuilder private var layersTab: some View {
        let chain = state.layerChain
        HStack(spacing: 6) {
            StudioIconButton(symbol: "arrow.uturn.backward", name: "Desfazer", shortcut: "⌘Z") { state.undo() }
                .disabled(!state.pro.canUndo)
            StudioIconButton(symbol: "arrow.uturn.forward", name: "Refazer", shortcut: "⇧⌘Z") { state.redo() }
                .disabled(!state.pro.canRedo)
            Text("\(state.pro.history.undoSteps.count) passos para trás")
                .font(metrics.font(11)).foregroundStyle(StudioDusk.faint)
            Spacer(minLength: 0)
        }
        Text("Cada resultado de IA é uma camada sobre a versão de onde veio. Esconda ou deixe transparente sem perder nada.")
            .font(metrics.font(11)).foregroundStyle(StudioDusk.faint).fixedSize(horizontal: false, vertical: true)
        ForEach(Array(chain.reversed().enumerated()), id: \.element.id) { _, version in
            layerRow(version, isBase: version.id == chain.first?.id)
        }
        if state.isLayerMix {
            Button("Mesclar em nova versão") { Task { await state.flattenLayers() } }
                .buttonStyle(Self.gridStyle(.primary))
        }
    }

    private func layerRow(_ version: ImageStudioVersion, isBase: Bool) -> some View {
        let hidden = state.pro.hiddenLayers.contains(version.id)
        let opacity = state.pro.layerOpacity[version.id] ?? 1
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                StudioThumbnail(source: .data(version.id, version.imageData), cache: Self.thumbnails)
                    .frame(width: 44, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.small, style: .continuous))
                    .opacity(hidden ? 0.4 : 1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(version.label + (version.id == state.selectedVersion?.id ? " · topo" : ""))
                        .font(metrics.font(12, weight: .semibold)).foregroundStyle(StudioDusk.ink).lineLimit(1)
                    Text(version.prompt ?? version.modelDisplayName).font(metrics.font(10.5)).foregroundStyle(StudioDusk.faint).lineLimit(1)
                }
                Spacer(minLength: 0)
                if isBase {
                    Image(systemName: "lock.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(StudioDusk.faint)
                        .accessibilityLabel("Base")
                } else {
                    StudioIconButton(symbol: hidden ? "eye.slash" : "eye", name: hidden ? "Mostrar a camada" : "Esconder a camada",
                                     side: .leading, isOn: !hidden) { state.toggleLayer(version.id) }
                }
            }
            if !isBase, !hidden {
                HStack(spacing: 6) {
                    Text("Opacidade").font(metrics.font(10.5)).foregroundStyle(StudioDusk.faint)
                    Slider(value: Binding(get: { opacity }, set: { state.setLayerOpacity(version.id, $0) }), in: 0...1) { editing in
                        if editing { state.recordUndo() }
                    }
                    .controlSize(.mini).tint(StudioDusk.accent)
                    .accessibilityLabel("Opacidade de \(version.label)")
                    Text("\(Int((opacity * 100).rounded()))%").font(metrics.font(10.5)).monospacedDigit().foregroundStyle(StudioDusk.muted)
                        .frame(width: 34, alignment: .trailing)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous)
            .fill(version.id == state.selectedVersion?.id ? StudioDusk.accent.opacity(0.14) : StudioDusk.ghost))
    }

    private static let thumbnails = ImageStudioThumbnailCache()

    // MARK: Parts

    private func statusLine(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(state.hasSelection ? StudioDusk.accent : StudioDusk.faint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(metrics.font(13, weight: .semibold)).foregroundStyle(StudioDusk.ink)
                Text(detail).font(metrics.font(11)).foregroundStyle(StudioDusk.faint).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(metrics.font(11, weight: .semibold)).foregroundStyle(StudioDusk.muted)
            .padding(.top, 2)
            .accessibilityAddTraits(.isHeader)
    }

    /// The label and its value on one line, the slider under them, and the slider's own action (Aplicar, − +) at the end
    /// of the slider's line, so a long label never squeezes the slider.
    private func slider<Accessory: View>(_ title: String, value: Binding<CGFloat>, range: ClosedRange<Double>, label: String,
                                         @ViewBuilder accessory: () -> Accessory) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(metrics.font(11)).foregroundStyle(StudioDusk.muted)
                Spacer(minLength: 4)
                Text(label).font(metrics.font(11)).monospacedDigit().foregroundStyle(StudioDusk.ink)
            }
            HStack(spacing: 6) {
                Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = CGFloat($0) }), in: range)
                    .controlSize(.small).tint(StudioDusk.accent)
                    .accessibilityLabel(title)
                    .accessibilityValue(label)
                accessory()
            }
        }
    }

    private func slider(_ title: String, value: Binding<CGFloat>, range: ClosedRange<Double>, label: String) -> some View {
        slider(title, value: value, range: range, label: label) { EmptyView() }
    }

    /// Two columns of equal width, so a third button never wraps onto a line of its own.
    private func buttonGrid<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), alignment: .leading, spacing: 8) {
            content()
        }
    }

    /// A push button that fills its grid cell; the words shrink a little before they would be cut.
    static func gridStyle(_ role: MiniBoxTheme.ActionRole) -> MiniBoxPushButtonStyle {
        MiniBoxPushButtonStyle(role: role, fillsWidth: true)
    }
}
