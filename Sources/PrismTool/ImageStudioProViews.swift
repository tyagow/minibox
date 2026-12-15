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

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onCommand = onCommand
        context.coordinator.onScroll = onScroll
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.detach() }

    func makeCoordinator() -> Coordinator { Coordinator(onCommand: onCommand, onScroll: onScroll) }

    @MainActor final class Coordinator {
        var onCommand: @MainActor (ImageStudioKeyCommand) -> Bool
        var onScroll: @MainActor (CGSize) -> Bool
        private weak var view: NSView?
        private var monitor: Any?

        init(onCommand: @escaping @MainActor (ImageStudioKeyCommand) -> Bool, onScroll: @escaping @MainActor (CGSize) -> Bool) {
            self.onCommand = onCommand
            self.onScroll = onScroll
        }

        func attach(to view: NSView) {
            self.view = view
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .scrollWheel]) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) ?? false } ? nil : event
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let view, let window = view.window, event.window === window else { return false }
            if event.type == .scrollWheel {
                let point = view.convert(event.locationInWindow, from: nil)
                guard view.bounds.contains(point), !event.modifierFlags.contains(.command) else { return false }
                return onScroll(CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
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

    /// Moves the zoomed picture, kept so an edge never leaves its frame.
    public func panBy(_ delta: CGSize, frame: CGSize) {
        pro.pan = Self.clampPan(CGSize(width: pro.pan.width + delta.width, height: pro.pan.height + delta.height), frame: frame, zoom: zoom)
    }

    nonisolated static func clampPan(_ pan: CGSize, frame: CGSize, zoom: CGFloat) -> CGSize {
        let maxX = max(0, (frame.width * zoom - frame.width) / 2), maxY = max(0, (frame.height * zoom - frame.height) / 2)
        return CGSize(width: min(maxX, max(-maxX, pan.width.isFinite ? pan.width : 0)),
                      height: min(maxY, max(-maxY, pan.height.isFinite ? pan.height : 0)))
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
            HStack(spacing: 4) {
                // Four equal tabs, icon over the name, so the row always fits the panel.
                HStack(spacing: 2) {
                    ForEach(ImageStudioInspectorTab.allCases) { tab in
                        InspectorTabButton(tab: tab, isOn: state.pro.inspectorTab == tab) {
                            withAnimation(StudioDusk.motion(reduceMotion)) { state.pro.inspectorTab = tab }
                        }
                    }
                }
                .padding(3)
                .background(Capsule(style: .continuous).fill(StudioDusk.inset))
                if let onClose {
                    StudioToolButton(symbol: "xmark", name: "Fechar o painel", tooltipSide: .bottom, size: 28, action: onClose)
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
        statusLine(symbol: pro.isFindingSubject ? "hourglass" : state.hasSelection ? "checkmark.circle.fill" : "circle.dashed",
                   title: pro.isFindingSubject ? "Procurando o objeto…" : state.selectionSummary ?? "Nada selecionado",
                   detail: pro.tool.editsSelection ? pro.tool.hint : "M seleção mágica · L laço · B pincel · E borracha")
        FlowWrapRow(spacing: 6) {
            Button { state.selectSubject() } label: { Label("Objeto principal", systemImage: "person.crop.rectangle") }
                .buttonStyle(StudioCapsuleButtonStyle(primary: !state.hasSelection, height: 30))
                .disabled(pro.isFindingSubject)
            Button { state.removeBackground() } label: { Label("Remover fundo", systemImage: "person.and.background.dotted") }
                .buttonStyle(StudioCapsuleButtonStyle(primary: false, height: 30))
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
        FlowWrapRow(spacing: 6) {
            StudioChip(title: "Inverter", symbol: "circle.lefthalf.filled") { state.invertSelection() }
            StudioChip(title: "Refinar", symbol: "scribble.variable") { state.refineSelection() }
                .disabled(!state.hasSelection)
            StudioChip(title: "Limpar", symbol: "xmark.circle") { state.clearSelection() }
                .disabled(!state.hasMask)
        }
        HStack(spacing: 6) {
            slider("Suavizar", value: Bindable(pro).featherRadius, range: 1...40, label: "\(Int(pro.featherRadius)) px")
            Button("Aplicar") { state.featherSelection() }
                .buttonStyle(StudioCapsuleButtonStyle(primary: false, height: 28))
                .disabled(!state.hasSelection)
        }
        HStack(spacing: 6) {
            slider("Expandir · contrair", value: Bindable(pro).expandAmount, range: 1...40, label: "\(Int(pro.expandAmount)) px")
            StudioToolButton(symbol: "minus", name: "Contrair a seleção", tooltipSide: .bottom, size: 28) { state.growSelection(false) }
                .disabled(!state.hasSelection)
            StudioToolButton(symbol: "plus", name: "Expandir a seleção", tooltipSide: .bottom, size: 28) { state.growSelection(true) }
                .disabled(!state.hasSelection)
        }
        sectionTitle("Com a seleção")
        FlowWrapRow(spacing: 6) {
            Button { state.pro.inspectorTab = .ai } label: { Label("Ações de IA", systemImage: "sparkles") }
                .buttonStyle(StudioCapsuleButtonStyle(primary: state.hasSelection, height: 30))
                .disabled(!state.hasMask)
            Button { Task { await state.isolateSelection() } } label: { Label("Isolar", systemImage: "square.on.square.dashed") }
                .buttonStyle(StudioCapsuleButtonStyle(primary: false, height: 30))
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
                FlowWrapRow(spacing: 4) {
                    ForEach([ImageStudioCropAspect.sixteenNine, .nineSixteen, .square, .fourFive, .threeTwo]) { aspect in
                        StudioChip(title: aspect.title, isOn: state.pro.expandAspect == aspect, height: 24) { state.pro.expandAspect = aspect }
                    }
                }
            }
            if action == .relight {
                FlowWrapRow(spacing: 4) {
                    ForEach(ImageStudioLight.allCases.filter { $0 != .natural }) { light in
                        StudioChip(title: light.title, isOn: state.light == light, height: 24) { state.light = light }
                    }
                }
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
                .buttonStyle(StudioCapsuleButtonStyle(primary: false, height: 28))
        } else if action.needsSelection, !state.hasMask {
            Button("Selecionar") { state.selectTool(.magic) }
                .buttonStyle(StudioCapsuleButtonStyle(primary: false, height: 28))
        } else {
            Button("Fazer") { state.runAIAction(action, session: session) }
                .buttonStyle(StudioCapsuleButtonStyle(primary: true, height: 28))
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
        FlowWrapRow(spacing: 4) {
            ForEach([ImageStudioCropAspect.square, .fourFive, .nineSixteen, .sixteenNine, .threeTwo]) { aspect in
                StudioChip(title: aspect.title, isOn: state.cropRect != nil && state.cropAspect == aspect, height: 26) {
                    if state.cropRect == nil { state.selectTool(.crop) }
                    state.setCropAspect(aspect)
                }
            }
        }
        HStack(spacing: 6) {
            StudioToolButton(symbol: "rotate.left", name: "Girar 90° à esquerda", tooltipSide: .bottom, size: 30) {
                Task { await state.applyLocalEdit(.rotate(clockwise: false)) }
            }
            StudioToolButton(symbol: "rotate.right", name: "Girar 90° à direita", tooltipSide: .bottom, size: 30) {
                Task { await state.applyLocalEdit(.rotate(clockwise: true)) }
            }
            StudioToolButton(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", name: "Espelhar na horizontal",
                             tooltipSide: .bottom, size: 30) {
                Task { await state.applyLocalEdit(.flip(horizontal: true)) }
            }
        }
        sectionTitle("Luz e cor")
        ForEach(ImageStudioAdjustments.Control.allCases) { control in
            slider(control.title, value: adjustmentBinding(control), range: control.range,
                   label: control.label(state.pro.adjustments[keyPath: control.keyPath]))
        }
        HStack(spacing: 8) {
            Button("Redefinir") { state.resetAdjustments() }
                .buttonStyle(StudioCapsuleButtonStyle(primary: false, height: 30))
                .disabled(state.pro.adjustments.isIdentity)
            Spacer(minLength: 0)
            Button("Aplicar como versão") { Task { await state.applyAdjustments() } }
                .buttonStyle(StudioCapsuleButtonStyle(primary: true, height: 30))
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
            StudioToolButton(symbol: "arrow.uturn.backward", name: "Desfazer", shortcut: "⌘Z", tooltipSide: .bottom, size: 30) { state.undo() }
                .disabled(!state.pro.canUndo)
            StudioToolButton(symbol: "arrow.uturn.forward", name: "Refazer", shortcut: "⇧⌘Z", tooltipSide: .bottom, size: 30) { state.redo() }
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
            Button { Task { await state.flattenLayers() } } label: { Label("Mesclar em nova versão", systemImage: "square.stack.3d.down.forward") }
                .buttonStyle(StudioCapsuleButtonStyle(primary: true, height: 30))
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
                    StudioToolButton(symbol: hidden ? "eye.slash" : "eye", name: hidden ? "Mostrar a camada" : "Esconder a camada",
                                     tooltipSide: .leading, isOn: !hidden, size: 28) { state.toggleLayer(version.id) }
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

    private func slider(_ title: String, value: Binding<CGFloat>, range: ClosedRange<Double>, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(metrics.font(11)).foregroundStyle(StudioDusk.muted)
                Spacer(minLength: 4)
                Text(label).font(metrics.font(11)).monospacedDigit().foregroundStyle(StudioDusk.ink)
            }
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = CGFloat($0) }), in: range)
                .controlSize(.small).tint(StudioDusk.accent)
                .accessibilityLabel(title)
                .accessibilityValue(label)
        }
    }
}

/// One tab of the inspector: its icon over its name, sharing the row equally with the others.
private struct InspectorTabButton: View {
    @Environment(\.miniboxScale) private var metrics
    let tab: ImageStudioInspectorTab
    let isOn: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: tab.symbol).font(.system(size: 12, weight: .semibold))
                Text(tab.title).font(metrics.font(10.5, weight: isOn ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(isOn ? StudioDusk.pearlInk : isHovering ? StudioDusk.ink : StudioDusk.muted)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(Capsule(style: .continuous).fill(isOn ? AnyShapeStyle(StudioDusk.pearl) : AnyShapeStyle(isHovering ? StudioDusk.hover : Color.clear)))
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
