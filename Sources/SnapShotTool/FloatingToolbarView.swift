import MiniBoxCore
import Observation
import SwiftUI
import Vision

public struct CaptureHoverTooltip: Equatable, Sendable {
    public let title: String
    public let keycap: String?
    public let detail: String?

    var text: String {
        [title, keycap, detail].compactMap { $0 }.joined(separator: " · ")
    }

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

    // Live Studio Rail toggle (rendered as sleek docked Obsidian side rail by CaptureCanvasView)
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
    public var onOpenImageStudio: (@MainActor () -> Void)?
    public var onSendToTicker: (@MainActor () -> Void)?
    var tickerDraft: SnapShotTickerDraft?
    public var onCancel: (@MainActor () -> Void)?

    var metadata: String {
        var labels = [String]()
        if smartGeometryEnabled && visionElementCount > 0 {
            labels.append("\(visionElementCount) elemento\(visionElementCount == 1 ? "" : "s")")
        }
        if stitchedCount > 0 { labels.append("\(stitchedCount) costura\(stitchedCount == 1 ? "" : "s")") }
        if relocationCount > 0 { labels.append("\(relocationCount) movido\(relocationCount == 1 ? "" : "s")") }
        if ghostActive { labels.append("Fantasma") }
        if probeSnapshot != nil { labels.append("Raio-X") }
        return labels.joined(separator: " · ")
    }

    public init() {}
}

struct FloatingToolbarView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var state: CaptureToolbarState
    let compact: Bool

    private let strokePresets: [CGFloat] = [2.5, 4.0, 7.0, 11.0]

    var body: some View {
        VStack(spacing: 6) {
            mainToolbarCard

            if let draft = state.tickerDraft {
                InlineRadarComposerCard(draft: draft) {
                    state.tickerDraft = nil
                    state.onLayoutInvalidated?()
                }
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .fixedSize()
        .onChange(of: state.tickerDraft != nil) { _, _ in
            state.onLayoutInvalidated?()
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
                            swatch: state.activeColor.swiftUIColor,
                            isActive: !state.isRelocateMode && state.activeTool == tool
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
                        disabled: !state.canUndo
                    ) {
                        state.onUndo?()
                    }

                    HUDActionButton(
                        symbol: "arrow.uturn.forward",
                        tooltip: CaptureHoverTooltip("Refazer", keycap: "⌘⇧Z"),
                        disabled: !state.canRedo
                    ) {
                        state.onRedo?()
                    }

                    HUDActionButton(
                        symbol: "trash",
                        tooltip: CaptureHoverTooltip("Limpar anotações", detail: "Remove desenhos e realocações"),
                        disabled: state.annotationCount == 0
                    ) {
                        state.onClear?()
                    }

                    divider

                    HUDActionButton(
                        symbol: "wand.and.stars",
                        tooltip: CaptureHoverTooltip(
                            state.smartGeometryEnabled ? "Desligar alinhamento automático" : "Ativar alinhamento automático",
                            keycap: "Ctrl para traço livre",
                            detail: state.smartGeometryEnabled
                                ? "Converte rabiscos em formas limpas e alinha aos elementos (\(state.visionElementCount) detectados)"
                                : "Clique para reativar alinhamento magnético e formas limpas"
                        ),
                        isHighlighted: state.smartGeometryEnabled
                    ) {
                        state.smartGeometryEnabled.toggle()
                        state.onToggleSmartGeometry?(state.smartGeometryEnabled)
                    }

                    HUDActionButton(
                        symbol: "viewfinder.rectangular",
                        tooltip: CaptureHoverTooltip("Enquadrar", keycap: "F", detail: "Ajusta o recorte ao card principal com margem simétrica")
                    ) {
                        state.onAutoFrame?()
                    }

                    aiDeckToggleButton

                    divider

                    HUDActionButton(
                        symbol: "pin.fill",
                        tooltip: CaptureHoverTooltip("Fixar na tela", keycap: "⌘P", detail: "Também salva referência para o modo Fantasma (D)")
                    ) {
                        state.onPin?()
                    }

                    HUDActionButton(
                        symbol: "square.and.arrow.down",
                        tooltip: CaptureHoverTooltip("Salvar PNG", keycap: "⌘S")
                    ) {
                        state.onSave?()
                    }

                    HUDActionButton(
                        symbol: "sparkles",
                        tooltip: CaptureHoverTooltip("Enviar ao Chat", keycap: "⌘I", detail: "Manda imagem + OCR focado dos rabiscos + app de origem")
                    ) {
                        state.onAskPrism?()
                    }

                    HUDActionButton(
                        symbol: "wand.and.stars.inverse",
                        tooltip: CaptureHoverTooltip("Abrir no Estúdio de Imagem", keycap: "⌘E",
                                                     detail: "Leva a captura com as anotações para editar com IA no Chat")
                    ) {
                        state.onOpenImageStudio?()
                    }

                    HUDActionButton(
                        symbol: "dot.radiowaves.left.and.right",
                        tooltip: CaptureHoverTooltip("Mandar ao Radar", detail: "Abre resumo estruturado editável para o Veto Radar")
                    ) {
                        state.onSendToTicker?()
                    }

                    Button {
                        state.onCopy?()
                    } label: {
                        let token = MiniBoxTheme.actionToken(for: .primary)
                        Label("Copiar", systemImage: "doc.on.doc.fill")
                            .font(metrics.font(11.5, weight: .semibold))
                            .foregroundStyle(token.foregroundColor)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(token.backgroundColor, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
                            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control).strokeBorder(token.borderColor, lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .miniBoxTooltip(CaptureHoverTooltip("Copiar imagem", keycap: "Enter / ⌘C", detail: state.stitchedCount > 0 ? "Copia os \(state.stitchedCount + 1) recortes costurados" : "Copia e salva na galeria").text)

                    HUDActionButton(
                        symbol: "xmark",
                        tooltip: CaptureHoverTooltip("Fechar captura", keycap: "Esc")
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
                            tooltip: CaptureHoverTooltip("Usar " + swatch.colorName)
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
                                tooltip: CaptureHoverTooltip("Espessura \(width.formatted()) pt", keycap: "[ / ]", detail: "Ou use a rolagem do mouse")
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
                            tooltip: CaptureHoverTooltip("Preenchimento", keycap: "Option", detail: "Alterna forma vazada ou preenchida")
                        ) {
                            state.filledShapes.toggle()
                            state.onToggleFilled?(state.filledShapes)
                        }
                    }

                    Text(state.isRelocateMode ? "Arraste Correção" : "\(state.activeTool.title) · \(state.strokeWidth.formatted()) pt")
                        .font(metrics.font(11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(minWidth: 118, alignment: .trailing)
                }

                if !compact {
                    Spacer(minLength: 6)
                    Text(state.metadata)
                        .font(metrics.font(10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                        .lineLimit(1)
                        .frame(maxWidth: 292, alignment: .trailing)
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            MiniBoxGlassBackdrop(.popover, blurs: false)
                .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous)
            .strokeBorder(MiniBoxTheme.GlassShell.specularRim, lineWidth: 0.85).opacity(0.55))
        .environment(\.colorScheme, .dark)
        .shadow(color: .black.opacity(0.42), radius: 16, y: 6)
    }

    // MARK: - Prominent Inline IA & Superpoderes Toggle Button

    private var aiDeckToggleButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) {
                state.isAIDeckOpen.toggle()
            }
            state.onToggleAIDeck?(state.isAIDeckOpen)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "sparkles.rectangle.stack")
                    .foregroundStyle(StudioPalette.violet)
                    .font(metrics.font(12, weight: .semibold))
                Text("Estúdio IA")
                    .font(metrics.font(11, weight: .bold))
            }
            .foregroundStyle(StudioPalette.secondaryToken.foregroundColor)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(state.isAIDeckOpen ? StudioPalette.violet.opacity(0.16) : Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM))
            .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .miniBoxTooltip(CaptureHoverTooltip("Estúdio IA ao vivo", keycap: "K", detail: "Chat com voz + seletor de provider para editar, anotar, criar imagens e usar superpoderes").text)
        .accessibilityLabel("Estúdio IA ao vivo (K)")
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

    private var divider: some View {
        Rectangle()
            .fill(MiniBoxTheme.hudHairline)
            .frame(width: 1, height: 18)
            .padding(.horizontal, 2)
    }
}

// MARK: - HUD Interactive Controls

private struct HUDToolButton: View {
    let symbol: String
    let tooltip: CaptureHoverTooltip
    let swatch: Color
    let isActive: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: isActive ? .semibold : .regular))  // fixed: glyph fills a 28 pt tool button
                .foregroundStyle(isActive ? .white : (isHovering ? StudioPalette.secondaryToken.foregroundColor : MiniBoxTheme.Obsidian.muted))
                .frame(width: 28, height: 28)
                .background(
                    isActive ? swatch.opacity(0.24) : Color.white.opacity(isHovering ? 0.07 : 0),
                    in: RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM)
                        .strokeBorder(isActive ? swatch.opacity(0.62) : .clear, lineWidth: 1)
                )
                .overlay(alignment: .bottom) {
                    if isActive { Capsule().fill(swatch).frame(width: 14, height: 2).padding(.bottom, 2) }
                }
                .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
        }
        .miniBoxIconLabel(name: tooltip.title, shortcut: tooltip.keycap)
        .accessibilityHint(tooltip.detail ?? "")
    }
}

private struct HUDActionButton: View {
    let symbol: String
    let tooltip: CaptureHoverTooltip
    var disabled: Bool = false
    var isHighlighted: Bool = false
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))  // fixed: glyph fills a 28 pt button
                .foregroundStyle(isHovering && symbol == "xmark" ? MiniBoxTheme.actionToken(for: .destructive).foregroundColor
                                 : (isHovering || isHighlighted ? StudioPalette.secondaryToken.foregroundColor : MiniBoxTheme.Obsidian.muted))
                .frame(width: 28, height: 28)
                .background(Color.white.opacity(isHighlighted ? 0.10 : (isHovering && !disabled ? 0.05 : 0)),
                            in: RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM))
                .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
        }
        .miniBoxIconLabel(name: tooltip.title, shortcut: tooltip.keycap)
        .accessibilityHint(tooltip.detail ?? "")
    }
}

private extension AnnotationColor {
    var colorName: String {
        switch self {
        case .crimson: "vermelho"
        case .orange: "laranja"
        case .yellow: "amarelo"
        case .green: "verde"
        case .blue: "azul"
        case .purple: "roxo"
        case .white: "branco"
        case .black: "preto"
        default: "esta cor"
        }
    }
}

private struct HUDColorSwatchButton: View {
    let color: Color
    let isSelected: Bool
    let tooltip: CaptureHoverTooltip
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
        }
        .miniBoxIconLabel(name: tooltip.title)
    }
}

private struct HUDStrokePresetButton: View {
    let width: CGFloat
    let isSelected: Bool
    let tooltip: CaptureHoverTooltip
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
        }
        .miniBoxIconLabel(name: tooltip.title, shortcut: tooltip.keycap)
        .accessibilityHint(tooltip.detail ?? "")
    }
}

private struct HUDFillToggleButton: View {
    @Environment(\.miniboxScale) private var metrics
    let isFilled: Bool
    let tooltip: CaptureHoverTooltip
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: isFilled ? "square.fill" : "square")
                    .font(metrics.font(11))
                Text("Preencher")
                    .font(metrics.font(11, weight: .medium))
            }
            .foregroundStyle(isFilled ? .white : .white.opacity(isHovering ? 0.92 : 0.72))
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous)
                    .fill(
                        isFilled
                            ? Color.white.opacity(0.14)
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
        }
        .miniBoxTooltip(tooltip.text)
    }
}

// MARK: - Inline Radar Composer (renders directly inside .screenSaver overlay — never lost behind it)

private struct InlineRadarComposerCard: View {
    @Environment(\.miniboxScale) private var metrics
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
                    .font(metrics.font(13, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                Spacer()
                if reading {
                    ProgressView().controlSize(.small)
                }
            }
            TextEditor(text: $text)
                .font(metrics.font(12))
                .scrollContentBackground(.hidden)
                .foregroundStyle(.white)
                .focused($editing)
                .onChange(of: text) { reading = false }
                .frame(height: 130)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
                        .fill(Color.white.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                )
            HStack {
                if unavailable {
                    Text("O Radar está desligado. Ligue nos ajustes.")
                        .font(metrics.font(11))
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button("Cancelar") { onCancel() }
                    .buttonStyle(.plain)
                    .font(metrics.font(12, weight: .medium))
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
                .font(metrics.font(12, weight: .semibold))
                .foregroundStyle(StudioPalette.secondaryToken.foregroundColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous).fill(Color.white.opacity(0.10)))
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
    @Environment(\.miniboxScale) private var metrics
    @State private var text = ""
    @State private var reading = true
    @State private var unavailable = false
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 13 pt bold and 13 pt are the macOS headline and body at 1.0×; they grow with the text size.
            Label("Mandar ao Radar", systemImage: "dot.radiowaves.left.and.right")
                .font(metrics.font(13, weight: .bold))
            if reading {
                ProgressView("Lendo no dispositivo… Você já pode digitar.").controlSize(.small)
            } else {
                Text(text.isEmpty ? "Digite o texto que deseja enviar." : "Revise o resumo estruturado antes de enviar.")
                    .foregroundStyle(.secondary)
            }
            TextEditor(text: $text)
                .font(metrics.font(13))
                .focused($editing)
                .onChange(of: text) { reading = false }
                .frame(height: 180 * metrics.text)
                .padding(6)
                .background(.background, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control)))
                .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control)).stroke(.quaternary))
            HStack {
                if unavailable {
                    Text("O Radar está desligado. Ligue nos ajustes.").foregroundStyle(.secondary)
                }
                Spacer()
                // Drawn push buttons: the AppKit ones keep 13 pt whatever the text size (docs/DESIGN_SYSTEM.md §4).
                Button("Cancelar") { dismiss() }
                    .buttonStyle(.miniBoxSecondary)
                    .keyboardShortcut(.cancelAction)
                Button("Enviar") {
                    guard sendStructuredOrPlain() else {
                        unavailable = true
                        return
                    }
                    dismiss()
                    draft.onSent()
                }
                .buttonStyle(.miniBoxPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .font(metrics.font(13))
        .padding(20)
        .frame(width: 480 * metrics.text)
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
