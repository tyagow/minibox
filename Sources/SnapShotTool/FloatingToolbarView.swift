import MiniBoxCore
import Observation
import SwiftUI
import Vision

public struct CaptureHoverTooltip: Equatable, Sendable {
    public let title: String
    public let keycap: String?
    public let detail: String?

    public init(_ title: String, keycap: String? = nil, detail: String? = nil) {
        self.title = title
        self.keycap = keycap
        self.detail = detail
    }
}

@MainActor
@Observable
public final class CaptureToolbarState {
    public var activeTool: AnnotationTool = .arrow
    public var activeColor: AnnotationColor = .crimson
    public var strokeWidth: CGFloat = 4.0
    public var filledShapes: Bool = false
    public var canUndo: Bool = false
    public var canRedo: Bool = false
    public var hasSelection: Bool = false
    public var annotationCount: Int = 0

    // Instant in-overlay Obsidian hover tooltip (works reliably on .screenSaver non-activating panels)
    public var hoveredTooltip: CaptureHoverTooltip?

    // Inline IA & Superpoderes Deck (replaces AppKit Menu which renders behind .screenSaver)
    public var isAIDeckOpen: Bool = false
    public var aiInstructionText: String = ""
    public var isEditingAIPrompt: Bool = false

    // Live Vision & Frontier Snapshot state
    public var smartGeometryEnabled: Bool = true
    public var visionElementCount: Int = 0
    public var isRelocateMode: Bool = false
    public var relocationCount: Int = 0
    public var stepBadgeCount: Int = 0
    public var stitchedCount: Int = 0
    public var ghostActive: Bool = false
    public var hasGhostReference: Bool = false
    public var ghostSummary: String?
    public var isWatchingRegion: Bool = false
    public var probeSnapshot: ElementProbeSnapshot?

    public var onSelectTool: (@MainActor (AnnotationTool) -> Void)?
    public var onSelectColor: (@MainActor (AnnotationColor) -> Void)?
    public var onChangeStrokeWidth: (@MainActor (CGFloat) -> Void)?
    public var onToggleFilled: (@MainActor (Bool) -> Void)?
    public var onToggleSmartGeometry: (@MainActor (Bool) -> Void)?
    public var onToggleAIDeck: (@MainActor (Bool) -> Void)?
    public var onLayoutInvalidated: (@MainActor () -> Void)?
    public var onAutoFrame: (@MainActor () -> Void)?
    public var onExtractStructured: (@MainActor (SnapshotExtractMode) -> Void)?
    public var onCopyStepReview: (@MainActor () -> Void)?
    public var onStitchAdd: (@MainActor () -> Void)?
    public var onStitchClear: (@MainActor () -> Void)?
    public var onToggleGhost: (@MainActor () -> Void)?
    public var onStartWatch: (@MainActor () -> Void)?
    public var onStopWatch: (@MainActor () -> Void)?
    public var onProbeElement: (@MainActor () -> Void)?
    public var onCopyProbeReport: (@MainActor () -> Void)?
    public var onToggleRelocateMode: (@MainActor () -> Void)?
    public var onClearRelocations: (@MainActor () -> Void)?
    public var onUndo: (@MainActor () -> Void)?
    public var onRedo: (@MainActor () -> Void)?
    public var onClear: (@MainActor () -> Void)?
    public var onCopy: (@MainActor () -> Void)?
    public var onSave: (@MainActor () -> Void)?
    public var onPin: (@MainActor () -> Void)?
    public var onAskPrism: (@MainActor () -> Void)?
    public var onSendToTicker: (@MainActor () -> Void)?
    var tickerDraft: SnapShotTickerDraft?
    public var onCancel: (@MainActor () -> Void)?

    public init() {}
}

struct FloatingToolbarView: View {
    @Bindable var state: CaptureToolbarState
    let compact: Bool
    @FocusState private var promptFocused: Bool

    private let strokePresets: [CGFloat] = [2.5, 4.0, 7.0, 11.0]

    var body: some View {
        VStack(spacing: 6) {
            // Fixed-height hover tooltip lane above the toolbar: zero layout jump, never clipped, always above .screenSaver.
            hoverTooltipLane
                .frame(height: 30)
                .allowsHitTesting(false)

            mainToolbarCard

            if state.isAIDeckOpen {
                aiSuperpowersDeck
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }

            if let draft = state.tickerDraft {
                InlineRadarComposerCard(draft: draft) {
                    state.tickerDraft = nil
                    state.onLayoutInvalidated?()
                }
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .fixedSize()
        .onChange(of: state.isAIDeckOpen) { _, _ in
            state.onLayoutInvalidated?()
        }
        .onChange(of: state.tickerDraft != nil) { _, _ in
            state.onLayoutInvalidated?()
        }
        .onChange(of: promptFocused) { _, focused in
            state.isEditingAIPrompt = focused
        }
    }

    // MARK: - Instant Obsidian Hover Tooltip Lane

    @ViewBuilder
    private var hoverTooltipLane: some View {
        if let tip = state.hoveredTooltip {
            HStack(spacing: 7) {
                Text(tip.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                if let keycap = tip.keycap, !keycap.isEmpty {
                    Text(keycap)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.white.opacity(0.14))
                        )
                }
                if let detail = tip.detail, !detail.isEmpty {
                    Text("·")
                        .foregroundStyle(.white.opacity(0.4))
                    Text(detail)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(Color(red: 0.06, green: 0.07, blue: 0.10, opacity: 0.96))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.9)
            )
            .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
        } else {
            Color.clear.frame(height: 1)
        }
    }

    // MARK: - Main Floating Bar

    private var mainToolbarCard: some View {
        VStack(spacing: MiniBoxTheme.spaceXS) {
            let layout = compact
                ? AnyLayout(VStackLayout(spacing: MiniBoxTheme.spaceXS))
                : AnyLayout(HStackLayout(spacing: MiniBoxTheme.spaceXXS))
            layout {
                HStack(spacing: MiniBoxTheme.spaceXXS) {
                    ForEach(AnnotationTool.allCases) { tool in
                        HUDToolButton(
                            symbol: tool.symbolName,
                            tooltip: toolTooltip(for: tool),
                            isActive: !state.isRelocateMode && state.activeTool == tool,
                            onHoverChanged: { setTooltip($0) }
                        ) {
                            state.isRelocateMode = false
                            state.activeTool = tool
                            state.onSelectTool?(tool)
                        }
                    }
                }

                HStack(spacing: MiniBoxTheme.spaceXXS) {
                    if !compact { divider }

                    HUDActionButton(
                        symbol: "arrow.uturn.backward",
                        tooltip: CaptureHoverTooltip("Desfazer", keycap: "⌘Z", detail: "Volta traço ou forma anterior"),
                        disabled: !state.canUndo,
                        onHoverChanged: { setTooltip($0) }
                    ) {
                        state.onUndo?()
                    }

                    HUDActionButton(
                        symbol: "arrow.uturn.forward",
                        tooltip: CaptureHoverTooltip("Refazer", keycap: "⌘⇧Z"),
                        disabled: !state.canRedo,
                        onHoverChanged: { setTooltip($0) }
                    ) {
                        state.onRedo?()
                    }

                    HUDActionButton(
                        symbol: "trash",
                        tooltip: CaptureHoverTooltip("Limpar anotações", detail: "Remove desenhos e realocações"),
                        disabled: state.annotationCount == 0,
                        onHoverChanged: { setTooltip($0) }
                    ) {
                        state.onClear?()
                    }

                    divider

                    HUDActionButton(
                        symbol: "wand.and.stars",
                        tooltip: CaptureHoverTooltip(
                            state.smartGeometryEnabled ? "Smart Ink + Vision ligado" : "Smart Ink + Vision desligado",
                            keycap: "Ctrl livre",
                            detail: state.smartGeometryEnabled
                                ? "Converte rabiscos em formas limpas e alinha aos elementos (\(state.visionElementCount) detectados)"
                                : "Clique para reativar alinhamento magnético e formas limpas"
                        ),
                        tint: state.smartGeometryEnabled ? .mint : .white.opacity(0.55),
                        isHighlighted: state.smartGeometryEnabled,
                        onHoverChanged: { setTooltip($0) }
                    ) {
                        state.smartGeometryEnabled.toggle()
                        state.onToggleSmartGeometry?(state.smartGeometryEnabled)
                    }

                    HUDActionButton(
                        symbol: "viewfinder.rectangular",
                        tooltip: CaptureHoverTooltip("Auto-enquadrar", keycap: "F", detail: "Ajusta o recorte ao card principal com margem simétrica"),
                        tint: Color(red: 0.44, green: 0.86, blue: 1.0),
                        onHoverChanged: { setTooltip($0) }
                    ) {
                        state.onAutoFrame?()
                    }

                    aiDeckToggleButton

                    divider

                    HUDActionButton(
                        symbol: "pin.fill",
                        tooltip: CaptureHoverTooltip("Fixar na tela", keycap: "⌘P", detail: "Também salva referência para o modo Fantasma (D)"),
                        onHoverChanged: { setTooltip($0) }
                    ) {
                        state.onPin?()
                    }

                    HUDActionButton(
                        symbol: "square.and.arrow.down",
                        tooltip: CaptureHoverTooltip("Salvar PNG", keycap: "⌘S"),
                        onHoverChanged: { setTooltip($0) }
                    ) {
                        state.onSave?()
                    }

                    HUDActionButton(
                        symbol: "sparkles",
                        tooltip: CaptureHoverTooltip("Enviar ao Chat (IA)", keycap: "⌘I", detail: "Manda imagem + OCR focado dos rabiscos + app de origem"),
                        tint: Color(red: 0.68, green: 0.62, blue: 1.0),
                        onHoverChanged: { setTooltip($0) }
                    ) {
                        state.onAskPrism?()
                    }

                    HUDActionButton(
                        symbol: "dot.radiowaves.left.and.right",
                        tooltip: CaptureHoverTooltip("Mandar ao Radar", detail: "Abre resumo estruturado editável para o Veto Radar"),
                        tint: .mint,
                        onHoverChanged: { setTooltip($0) }
                    ) {
                        state.onSendToTicker?()
                    }

                    MiniAppActionButton(
                        "Copiar",
                        symbolName: "doc.on.doc.fill",
                        variant: .primary,
                        size: .compact,
                        accent: MiniBoxTheme.vermilion
                    ) {
                        state.onCopy?()
                    }
                    .onHover { hovering in
                        setTooltip(hovering ? CaptureHoverTooltip("Copiar imagem", keycap: "Enter / ⌘C", detail: state.stitchedCount > 0 ? "Copia os \(state.stitchedCount + 1) recortes costurados" : "Copia e salva na galeria") : nil)
                    }

                    HUDActionButton(
                        symbol: "xmark",
                        tooltip: CaptureHoverTooltip("Fechar captura", keycap: "Esc"),
                        tint: MiniBoxTheme.signalRed,
                        onHoverChanged: { setTooltip($0) }
                    ) {
                        state.onCancel?()
                    }
                }
            }

            layout {
                HStack(spacing: MiniBoxTheme.spaceXS) {
                    ForEach(AnnotationColor.palette) { swatch in
                        HUDColorSwatchButton(
                            color: swatch.swiftUIColor,
                            isSelected: state.activeColor == swatch,
                            onHoverChanged: { hovering in
                                setTooltip(hovering ? CaptureHoverTooltip("Cor do traço", detail: "Altera a cor ativa ou do item selecionado") : nil)
                            }
                        ) {
                            state.activeColor = swatch
                            state.onSelectColor?(swatch)
                        }
                    }
                }

                HStack(spacing: 8) {
                    if !compact { divider }
                    HStack(spacing: 4) {
                        ForEach(strokePresets, id: \.self) { width in
                            HUDStrokePresetButton(
                                width: width,
                                isSelected: state.strokeWidth == width,
                                onHoverChanged: { hovering in
                                    setTooltip(hovering ? CaptureHoverTooltip("Espessura \(width.formatted()) pt", keycap: "[ / ]", detail: "Ou use a rolagem do mouse") : nil)
                                }
                            ) {
                                state.strokeWidth = width
                                state.onChangeStrokeWidth?(width)
                            }
                        }
                    }

                    if state.activeTool == .rectangle || state.activeTool == .ellipse {
                        divider
                        HUDFillToggleButton(
                            isFilled: state.filledShapes,
                            onHoverChanged: { hovering in
                                setTooltip(hovering ? CaptureHoverTooltip("Preenchimento", keycap: "Option", detail: "Alterna forma vazada ou preenchida") : nil)
                            }
                        ) {
                            state.filledShapes.toggle()
                            state.onToggleFilled?(state.filledShapes)
                        }
                    }

                    Text(state.isRelocateMode ? "Arraste Correção" : "\(state.activeTool.title) · \(state.strokeWidth.formatted()) pt")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(minWidth: 118, alignment: .trailing)
                }

                if !compact {
                    Spacer(minLength: 6)
                    if state.smartGeometryEnabled && state.visionElementCount > 0 {
                        statusChip("Vision · \(state.visionElementCount)", tint: .mint)
                    }
                    if state.stitchedCount > 0 {
                        statusChip("Costura · \(state.stitchedCount + 1)", tint: Color(red: 0.42, green: 0.86, blue: 1.0))
                    }
                    if state.ghostActive {
                        statusChip("Fantasma (D)", tint: .orange)
                    }
                    if state.isRelocateMode || state.relocationCount > 0 {
                        let label = state.relocationCount > 0 ? "Mover · \(state.relocationCount)" : "Mover (⌘⇧)"
                        statusChip(label, tint: .mint)
                    }
                    if state.probeSnapshot != nil {
                        statusChip("Raio-X (X)", tint: Color(red: 0.72, green: 0.64, blue: 1.0))
                    }
                    hudShortcutHint("K", label: "IA")
                    hudShortcutHint("↵", label: "Copiar")
                }
            }
            .padding(.horizontal, 4)
        }
        .miniAppFloatingCard(
            cornerRadius: MiniBoxTheme.radiusLG - 2,
            showsDragHandle: false,
            darkChrome: true,
            padding: EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10)
        )
    }

    // MARK: - Prominent Inline IA & Superpoderes Toggle Button

    private var aiDeckToggleButton: some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                state.isAIDeckOpen.toggle()
            }
            state.onToggleAIDeck?(state.isAIDeckOpen)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.system(size: 12, weight: .semibold))
                Text("IA")
                    .font(.system(size: 11, weight: .bold))
                Image(systemName: state.isAIDeckOpen ? "chevron.up" : "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .opacity(0.8)
            }
            .foregroundStyle(state.isAIDeckOpen || hasActiveSuperpower ? Color.white : Color(red: 0.80, green: 0.75, blue: 1.0))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                    .fill(
                        state.isAIDeckOpen
                            ? Color(red: 0.45, green: 0.36, blue: 0.94)
                            : (hasActiveSuperpower ? Color.mint.opacity(0.24) : Color(red: 0.48, green: 0.40, blue: 0.96, opacity: 0.22))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                    .strokeBorder(
                        state.isAIDeckOpen
                            ? Color.white.opacity(0.32)
                            : Color(red: 0.68, green: 0.62, blue: 1.0, opacity: 0.45),
                        lineWidth: 0.85
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            setTooltip(hovering ? CaptureHoverTooltip("Painel de IA & Superpoderes", keycap: "K", detail: "Prompt rápido, Extrair, Legenda 1-2-3, Costura, Fantasma, Vigia, Raio-X e Mover") : nil)
        }
        .accessibilityLabel("Painel de IA e Superpoderes (K)")
    }

    // MARK: - Inline Obsidian IA & Superpoderes Deck (100% visible at .screenSaver level)

    private var aiSuperpowersDeck: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 1. Direct AI Prompt Row (2b)
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(red: 0.72, green: 0.66, blue: 1.0))
                TextField("Pergunta ou instrução pra IA sobre este recorte…", text: $state.aiInstructionText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .focused($promptFocused)
                    .onSubmit {
                        state.onAskPrism?()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(promptFocused ? Color(red: 0.68, green: 0.62, blue: 1.0).opacity(0.75) : Color.white.opacity(0.12), lineWidth: 0.9)
                    )

                deckPillButton("Chat", symbol: "arrow.up.circle.fill", accent: Color(red: 0.56, green: 0.48, blue: 1.0)) {
                    state.onAskPrism?()
                }
                .onHover { setTooltip($0 ? CaptureHoverTooltip("Enviar ao Chat (IA)", keycap: "⌘I", detail: "Envia a imagem anotada + OCR focado + sua instrução") : nil) }

                deckPillButton("Radar", symbol: "dot.radiowaves.left.and.right", accent: .mint) {
                    state.onSendToTicker?()
                }
                .onHover { setTooltip($0 ? CaptureHoverTooltip("Mandar ao Radar", detail: "Abre o card estruturado para publicar no Veto Radar") : nil) }
            }

            // 2. Structured Extract (2c) + Step Review (2d)
            VStack(alignment: .leading, spacing: 5) {
                deckSectionLabel("EXTRAIR & REVISÃO (VISION LOCAL · 0 MS DE REDE)")
                HStack(spacing: 6) {
                    ForEach(SnapshotExtractMode.allCases) { mode in
                        deckTile(
                            title: mode.title,
                            symbol: mode.symbolName,
                            keycap: nil,
                            tint: Color(red: 0.44, green: 0.86, blue: 1.0),
                            isActive: false,
                            tooltip: CaptureHoverTooltip("Extrair \(mode.title)", detail: "Reconhece via Apple Vision e copia limpo pro clipboard")
                        ) {
                            state.onExtractStructured?(mode)
                        }
                    }

                    let badgeSuffix = state.stepBadgeCount > 0 ? " (\(state.stepBadgeCount))" : ""
                    deckTile(
                        title: "Legenda 1,2,3\(badgeSuffix)",
                        symbol: "list.number",
                        keycap: "N",
                        tint: .mint,
                        isActive: state.stepBadgeCount > 0,
                        tooltip: CaptureHoverTooltip("Legenda automática 1, 2, 3", detail: "Lê o texto sob cada pino numerado e copia bullets de review")
                    ) {
                        state.onCopyStepReview?()
                    }
                }
            }

            // 3. Frontier Capture Superpowers (2e, 2f, 2g, 2h, 2i, 2j) — 3x2 grid so zero labels ever truncate!
            VStack(alignment: .leading, spacing: 5) {
                deckSectionLabel("SUPERPODERES DE CAPTURA")
                let columns = [
                    GridItem(.flexible(), spacing: 6),
                    GridItem(.flexible(), spacing: 6),
                    GridItem(.flexible(), spacing: 6)
                ]
                LazyVGrid(columns: columns, spacing: 6) {
                    deckTile(
                        title: "Auto-Enquadrar",
                        symbol: "viewfinder.rectangular",
                        keycap: "F",
                        tint: Color(red: 0.44, green: 0.86, blue: 1.0),
                        isActive: false,
                        tooltip: CaptureHoverTooltip("Auto-Enquadrar", keycap: "F", detail: "Enquadra o card/bloco principal com margem simétrica de 16 pt")
                    ) {
                        state.onAutoFrame?()
                    }

                    deckTile(
                        title: state.stitchedCount > 0 ? "Costura (\(state.stitchedCount + 1))" : "Costura",
                        symbol: "rectangle.stack.badge.plus",
                        keycap: "⌘",
                        tint: Color(red: 0.42, green: 0.86, blue: 1.0),
                        isActive: state.stitchedCount > 0,
                        tooltip: CaptureHoverTooltip("Costura Multi-Monitor", keycap: "⌘+arrastar", detail: "Guarda este recorte e junta até 4 recortes em uma única imagem")
                    ) {
                        state.onStitchAdd?()
                    }

                    deckTile(
                        title: state.ghostActive ? "Fantasma ON" : "Fantasma",
                        symbol: "square.on.square.intersection.dashed",
                        keycap: "D",
                        tint: .orange,
                        isActive: state.ghostActive,
                        disabled: !state.hasGhostReference && !state.ghostActive,
                        tooltip: CaptureHoverTooltip(
                            "Fantasma · Antes/Depois",
                            keycap: "D",
                            detail: state.hasGhostReference
                                ? "Sobrepõe o último print com cortina interativa e contorno de diffs"
                                : "Copie ou fixe (⌘P) um print antes para habilitar comparação"
                        )
                    ) {
                        state.onToggleGhost?()
                    }

                    deckTile(
                        title: state.isWatchingRegion ? "Parar Vigia" : "Vigia → Radar",
                        symbol: state.isWatchingRegion ? "eye.slash" : "eye.trianglebadge.exclamationmark",
                        keycap: "W",
                        tint: .mint,
                        isActive: state.isWatchingRegion,
                        tooltip: CaptureHoverTooltip("Vigia de Região", keycap: "W", detail: "Monitora a cada 2s (15 min) e alerta o Radar com OCR antes→depois")
                    ) {
                        if state.isWatchingRegion {
                            state.onStopWatch?()
                        } else {
                            state.onStartWatch?()
                        }
                    }

                    deckTile(
                        title: "Raio-X AX",
                        symbol: "scope",
                        keycap: "X",
                        tint: Color(red: 0.72, green: 0.64, blue: 1.0),
                        isActive: state.probeSnapshot != nil,
                        tooltip: CaptureHoverTooltip("Raio-X do Elemento", keycap: "X", detail: "Lê Accessibility API + OCR visível e detecta divergência de rótulo")
                    ) {
                        state.onProbeElement?()
                    }

                    deckTile(
                        title: state.relocationCount > 0 ? "Mover (\(state.relocationCount))" : "Arraste Correção",
                        symbol: "arrow.up.and.down.and.arrow.left.and.right",
                        keycap: "⌘⇧",
                        tint: .mint,
                        isActive: state.isRelocateMode || state.relocationCount > 0,
                        tooltip: CaptureHoverTooltip("Arraste a Correção", keycap: "⌘⇧+arrastar", detail: "Arrasta o elemento fotografado e mede Δx / Δy exato em pt")
                    ) {
                        state.onToggleRelocateMode?()
                    }
                }

                // Secondary quick clear/copy controls when active
                if state.stitchedCount > 0 || state.relocationCount > 0 || state.probeSnapshot != nil {
                    HStack(spacing: 8) {
                        if state.stitchedCount > 0 {
                            deckMicroAction("Limpar costura (\(state.stitchedCount))", tint: .orange) {
                                state.onStitchClear?()
                            }
                        }
                        if state.relocationCount > 0 {
                            deckMicroAction("Limpar realocações (\(state.relocationCount))", tint: .orange) {
                                state.onClearRelocations?()
                            }
                        }
                        if state.probeSnapshot != nil {
                            deckMicroAction("Copiar ficha Raio-X", tint: Color(red: 0.72, green: 0.64, blue: 1.0)) {
                                state.onCopyProbeReport?()
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .frame(width: 680, alignment: .leading)
        .miniAppFloatingCard(
            cornerRadius: MiniBoxTheme.radiusLG - 2,
            showsDragHandle: false,
            darkChrome: true,
            padding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        )
    }

    private func deckSectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(.white.opacity(0.48))
    }

    private func deckTile(
        title: String,
        symbol: String,
        keycap: String?,
        tint: Color,
        isActive: Bool,
        disabled: Bool = false,
        tooltip: CaptureHoverTooltip,
        action: @escaping () -> Void
    ) -> some View {
        HUDDeckTileButton(
            title: title,
            symbol: symbol,
            keycap: keycap,
            tint: tint,
            isActive: isActive,
            disabled: disabled,
            tooltip: tooltip,
            onHoverChanged: { setTooltip($0) },
            action: action
        )
    }

    private func deckPillButton(_ title: String, symbol: String, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(accent.opacity(0.85))
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func deckMicroAction(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(tint.opacity(0.14))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(tint.opacity(0.35), lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
    }

    private func toolTooltip(for tool: AnnotationTool) -> CaptureHoverTooltip {
        let detail: String = switch tool {
        case .select: "Move seleção ou anotações já desenhadas"
        case .pen: state.smartGeometryEnabled ? "Traço smooth + converte formas automaticamente (segure Ctrl p/ livre)" : "Desenho à mão livre"
        case .highlighter: state.smartGeometryEnabled ? "Trava automaticamente na linha de texto (Vision)" : "Destaque translúcido"
        case .arrow: "Aponta para elementos com snap magnético Vision"
        case .line: "Linha reta com snap de 0° / 45° / 90°"
        case .rectangle: "Gruda nas bordas de botões e cards (Vision)"
        case .ellipse: "Círculo ou elipse alinhado a elementos"
        case .text: "Adiciona rótulo inline (Enter confirma)"
        case .pixelate: "Borra manualmente dados sensíveis"
        case .stepBadge: "Marca pinos 1, 2, 3 para Legenda automática"
        }
        return CaptureHoverTooltip(tool.title, keycap: tool.shortcutKey, detail: detail)
    }

    private func setTooltip(_ tip: CaptureHoverTooltip?) {
        if state.hoveredTooltip != tip {
            state.hoveredTooltip = tip
        }
    }

    private var hasActiveSuperpower: Bool {
        state.stitchedCount > 0 || state.ghostActive || state.isRelocateMode || state.relocationCount > 0 || state.probeSnapshot != nil || state.isWatchingRegion
    }

    private func statusChip(_ label: String, tint: Color) -> some View {
        Text(label)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.15))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(tint.opacity(0.35), lineWidth: 0.75)
            )
    }

    private func hudShortcutHint(_ key: String, label: String) -> some View {
        HStack(spacing: 3.5) {
            Text(key)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.78))
                .padding(.horizontal, 4.5)
                .padding(.vertical, 1.5)
                .background(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(MiniBoxTheme.hudSurface)
                )
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.52))
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(MiniBoxTheme.hudHairline)
            .frame(width: 1, height: 18)
            .padding(.horizontal, 2)
    }
}

// MARK: - HUD Interactive Controls

private struct HUDDeckTileButton: View {
    let title: String
    let symbol: String
    let keycap: String?
    let tint: Color
    let isActive: Bool
    let disabled: Bool
    let tooltip: CaptureHoverTooltip
    let onHoverChanged: (CaptureHoverTooltip?) -> Void
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(disabled ? .white.opacity(0.28) : (isActive ? .white : tint))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(disabled ? .white.opacity(0.32) : .white.opacity(isHovering || isActive ? 0.98 : 0.88))
                    .lineLimit(1)
                if let keycap {
                    Text(keycap)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(disabled ? .white.opacity(0.25) : .white.opacity(0.75))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.white.opacity(0.12))
                        )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isActive
                            ? tint.opacity(0.28)
                            : (isHovering && !disabled ? Color.white.opacity(0.12) : Color.white.opacity(0.055))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        isActive
                            ? tint.opacity(0.65)
                            : (isHovering && !disabled ? tint.opacity(0.45) : Color.white.opacity(0.10)),
                        lineWidth: 0.85
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
            onHoverChanged(hovering ? tooltip : nil)
        }
        .accessibilityLabel(tooltip.title)
    }
}

private struct HUDToolButton: View {
    let symbol: String
    let tooltip: CaptureHoverTooltip
    let isActive: Bool
    let onHoverChanged: (CaptureHoverTooltip?) -> Void
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? Color.white : Color.white.opacity(isHovering ? 0.96 : 0.76))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                        .fill(
                            isActive
                                ? MiniBoxTheme.vermilion
                                : (isHovering ? MiniBoxTheme.hudHover : MiniBoxTheme.hudSurface)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                        .strokeBorder(
                            isActive
                                ? Color.white.opacity(0.24)
                                : (isHovering ? MiniBoxTheme.hudHairline : Color.clear),
                            lineWidth: 0.75
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
            onHoverChanged(hovering ? tooltip : nil)
        }
        .accessibilityLabel(tooltip.title)
    }
}

private struct HUDActionButton: View {
    let symbol: String
    let tooltip: CaptureHoverTooltip
    var disabled: Bool = false
    var tint: Color = .white.opacity(0.86)
    var isHighlighted: Bool = false
    let onHoverChanged: (CaptureHoverTooltip?) -> Void
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(disabled ? Color.white.opacity(0.24) : (isHovering ? tint.opacity(1.0) : tint))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                        .fill(
                            isHighlighted && !disabled
                                ? tint.opacity(0.18)
                                : (isHovering && !disabled ? MiniBoxTheme.hudHover : Color.white.opacity(0.055))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                        .strokeBorder(
                            isHighlighted && !disabled
                                ? tint.opacity(0.45)
                                : (isHovering && !disabled ? MiniBoxTheme.hudHairline : Color.clear),
                            lineWidth: 0.75
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
            onHoverChanged(hovering ? tooltip : nil)
        }
        .accessibilityLabel(tooltip.title)
    }
}

private struct HUDColorSwatchButton: View {
    let color: Color
    let isSelected: Bool
    let onHoverChanged: (Bool) -> Void
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .frame(width: 16, height: 16)
                .overlay(
                    Circle()
                        .strokeBorder(
                            isSelected
                                ? Color.white
                                : Color.white.opacity(isHovering ? 0.65 : 0.28),
                            lineWidth: isSelected ? 2.2 : 1
                        )
                )
                .scaleEffect(isSelected ? 1.18 : (isHovering ? 1.10 : 1.0))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
            onHoverChanged(hovering)
        }
    }
}

private struct HUDStrokePresetButton: View {
    let width: CGFloat
    let isSelected: Bool
    let onHoverChanged: (Bool) -> Void
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.white.opacity(0.22)
                            : (isHovering ? MiniBoxTheme.hudHover : Color.clear)
                    )
                    .frame(width: 22, height: 22)
                Circle()
                    .fill(Color.white.opacity(isSelected ? 1.0 : (isHovering ? 0.85 : 0.60)))
                    .frame(width: min(13, width + 2.5), height: min(13, width + 2.5))
            }
            .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
            onHoverChanged(hovering)
        }
    }
}

private struct HUDFillToggleButton: View {
    let isFilled: Bool
    let onHoverChanged: (Bool) -> Void
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: isFilled ? "square.fill" : "square")
                    .font(.system(size: 11))
                Text("Fill")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(isFilled ? .white : .white.opacity(isHovering ? 0.92 : 0.72))
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous)
                    .fill(
                        isFilled
                            ? MiniBoxTheme.vermilion
                            : (isHovering ? MiniBoxTheme.hudHover : MiniBoxTheme.hudSurface)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous)
                    .strokeBorder(
                        isFilled ? Color.white.opacity(0.24) : MiniBoxTheme.hudHairline.opacity(isHovering ? 1 : 0.4),
                        lineWidth: 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
            onHoverChanged(hovering)
        }
    }
}

// MARK: - Inline Radar Composer (renders directly inside .screenSaver overlay — never lost behind it)

private struct InlineRadarComposerCard: View {
    let draft: SnapShotTickerDraft
    let onCancel: () -> Void
    @State private var text = ""
    @State private var reading = true
    @State private var unavailable = false
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Mandar ao Radar", systemImage: "dot.radiowaves.left.and.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.mint)
                Spacer()
                if reading {
                    ProgressView().controlSize(.small)
                }
            }
            TextEditor(text: $text)
                .font(.system(size: 12))
                .scrollContentBackground(.hidden)
                .foregroundStyle(.white)
                .focused($editing)
                .onChange(of: text) { reading = false }
                .frame(height: 130)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                )
            HStack {
                if unavailable {
                    Text("O Radar está desligado. Ligue nos ajustes.")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button("Cancelar") { onCancel() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.76))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                Button("Enviar ao Radar") {
                    guard sendStructuredOrPlain() else {
                        unavailable = true
                        return
                    }
                    onCancel()
                    draft.onSent()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.mint))
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .frame(width: 520)
        .miniAppFloatingCard(
            cornerRadius: MiniBoxTheme.radiusLG - 2,
            showsDragHandle: false,
            darkChrome: true,
            padding: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
        )
        .task {
            editing = true
            if let prefilled = draft.initialText?.trimmingCharacters(in: .whitespacesAndNewlines),
               !prefilled.isEmpty {
                text = prefilled
                reading = false
                return
            }
            let recognized = await SnapShotTickerPreview.recognize(draft.image)
            guard !Task.isCancelled, reading, text.isEmpty else { return }
            text = recognized
            reading = false
        }
    }

    private func sendStructuredOrPlain() -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let titleOverride = draft.titleOverride, !titleOverride.isEmpty {
            let brief = SnapshotAnnotatedBrief(
                title: titleOverride,
                promptMarkdown: trimmed,
                focusedOCR: [],
                stepCalloutCount: 0,
                sourceContext: "SnapShot"
            )
            return SnapshotAgentActionBuilder.dispatch(
                compositeImage: draft.image,
                brief: brief,
                target: .vetoRadar
            )
        }
        return SnapShotHandoff.sendToTicker(confirmedText: trimmed)
    }
}

struct SnapShotTickerDraft: Identifiable {
    let id = UUID()
    let image: CGImage
    var initialText: String? = nil
    var titleOverride: String? = nil
    let onSent: @MainActor () -> Void
}

struct SnapShotTickerPreview: View {
    let draft: SnapShotTickerDraft
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var reading = true
    @State private var unavailable = false
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Mandar ao Radar", systemImage: "dot.radiowaves.left.and.right")
                .font(.headline)
            if reading {
                ProgressView("Lendo no dispositivo… Você já pode digitar.").controlSize(.small)
            } else {
                Text(text.isEmpty ? "Digite o texto que deseja enviar." : "Revise o resumo estruturado antes de enviar.")
                    .foregroundStyle(.secondary)
            }
            TextEditor(text: $text)
                .font(.body)
                .focused($editing)
                .onChange(of: text) { reading = false }
                .frame(height: 180)
                .padding(6)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
            HStack {
                if unavailable {
                    Text("O Radar está desligado. Ligue nos ajustes.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancelar") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Enviar") {
                    guard sendStructuredOrPlain() else {
                        unavailable = true
                        return
                    }
                    dismiss()
                    draft.onSent()
                }
                .buttonStyle(.borderedProminent)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
        .task {
            editing = true
            if let prefilled = draft.initialText?.trimmingCharacters(in: .whitespacesAndNewlines),
               !prefilled.isEmpty {
                text = prefilled
                reading = false
                return
            }
            let recognized = await Self.recognize(draft.image)
            // A slow Vision startup must never replace text entered by hand.
            guard !Task.isCancelled, reading, text.isEmpty else { return }
            text = recognized
            reading = false
        }
    }

    private func sendStructuredOrPlain() -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let titleOverride = draft.titleOverride, !titleOverride.isEmpty {
            let brief = SnapshotAnnotatedBrief(
                title: titleOverride,
                promptMarkdown: trimmed,
                focusedOCR: [],
                stepCalloutCount: 0,
                sourceContext: "SnapShot"
            )
            return SnapshotAgentActionBuilder.dispatch(
                compositeImage: draft.image,
                brief: brief,
                target: .vetoRadar
            )
        }
        return SnapShotHandoff.sendToTicker(confirmedText: trimmed)
    }

    nonisolated static func recognize(_ image: CGImage) async -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
        } catch {
            return ""
        }
    }
}
