import MiniBoxCore
import Observation
import SwiftUI
import Vision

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

    // Frontier Snapshot superpower state
    public var smartGeometryEnabled: Bool = true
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

    private let strokePresets: [CGFloat] = [2.5, 4.0, 7.0, 11.0]

    var body: some View {
        VStack(spacing: MiniBoxTheme.spaceXS) {
            let layout = compact
                ? AnyLayout(VStackLayout(spacing: MiniBoxTheme.spaceXS))
                : AnyLayout(HStackLayout(spacing: MiniBoxTheme.spaceXXS))
            layout {
                HStack(spacing: MiniBoxTheme.spaceXXS) {
                    ForEach(AnnotationTool.allCases) { tool in
                        HUDToolButton(
                            symbol: tool.symbolName,
                            tooltip: "\(tool.title) (\(tool.shortcutKey))",
                            isActive: state.activeTool == tool
                        ) {
                            state.activeTool = tool
                            state.onSelectTool?(tool)
                        }
                    }
                }

                HStack(spacing: MiniBoxTheme.spaceXXS) {
                    if !compact { divider }

                    HUDActionButton(
                        symbol: "arrow.uturn.backward",
                        tooltip: "Desfazer (⌘Z)",
                        disabled: !state.canUndo
                    ) {
                        state.onUndo?()
                    }

                    HUDActionButton(
                        symbol: "arrow.uturn.forward",
                        tooltip: "Refazer (⌘⇧Z)",
                        disabled: !state.canRedo
                    ) {
                        state.onRedo?()
                    }

                    HUDActionButton(
                        symbol: "trash",
                        tooltip: "Apagar todos os desenhos",
                        disabled: state.annotationCount == 0
                    ) {
                        state.onClear?()
                    }

                    divider

                    HUDActionButton(
                        symbol: "wand.and.stars",
                        tooltip: state.smartGeometryEnabled
                            ? "Traço smooth + alinhamento Vision ativo (clique para desligar)"
                            : "Ativar traço smooth + alinhamento Vision",
                        tint: state.smartGeometryEnabled ? .mint : .white.opacity(0.62)
                    ) {
                        state.smartGeometryEnabled.toggle()
                        state.onToggleSmartGeometry?(state.smartGeometryEnabled)
                    }

                    HUDActionButton(
                        symbol: "viewfinder.rectangular",
                        tooltip: "Auto-enquadrar conteúdo (F)",
                        tint: Color(red: 0.44, green: 0.86, blue: 1.0)
                    ) {
                        state.onAutoFrame?()
                    }

                    superpowersMenu

                    divider

                    HUDActionButton(
                        symbol: "pin.fill",
                        tooltip: "Fixar na tela (⌘P)"
                    ) {
                        state.onPin?()
                    }

                    HUDActionButton(
                        symbol: "square.and.arrow.down",
                        tooltip: "Salvar PNG (⌘S)"
                    ) {
                        state.onSave?()
                    }

                    HUDActionButton(
                        symbol: "sparkles",
                        tooltip: "Perguntar ao Chat (⌘I)",
                        tint: Color(red: 0.64, green: 0.58, blue: 1.0)
                    ) {
                        state.onAskPrism?()
                    }

                    HUDActionButton(
                        symbol: "dot.radiowaves.left.and.right",
                        tooltip: "Mandar ao Radar",
                        tint: .mint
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
                    .help("Copiar (⌘C ou Enter)")

                    HUDActionButton(
                        symbol: "xmark",
                        tooltip: "Sair (Esc)",
                        tint: MiniBoxTheme.signalRed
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
                            isSelected: state.activeColor == swatch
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
                                isSelected: state.strokeWidth == width
                            ) {
                                state.strokeWidth = width
                                state.onChangeStrokeWidth?(width)
                            }
                        }
                    }

                    if state.activeTool == .rectangle || state.activeTool == .ellipse {
                        divider
                        HUDFillToggleButton(isFilled: state.filledShapes) {
                            state.filledShapes.toggle()
                            state.onToggleFilled?(state.filledShapes)
                        }
                    }

                    Text("\(state.activeTool.title) · \(state.strokeWidth.formatted()) pt")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(width: 142, alignment: .trailing)
                }

                if !compact {
                    Spacer(minLength: 6)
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
                    hudShortcutHint("↵", label: "Copiar")
                    hudShortcutHint("⌘I", label: "Chat")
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
        .fixedSize()
        .sheet(item: $state.tickerDraft) { draft in
            SnapShotTickerPreview(draft: draft)
        }
    }

    private var superpowersMenu: some View {
        Menu {
            Section("Extrair estruturado") {
                ForEach(SnapshotExtractMode.allCases) { mode in
                    Button {
                        state.onExtractStructured?(mode)
                    } label: {
                        Label(mode.title, systemImage: mode.symbolName)
                    }
                }
            }

            Section("Anotações & Revisão") {
                Button {
                    state.onCopyStepReview?()
                } label: {
                    let suffix = state.stepBadgeCount > 0 ? " (\(state.stepBadgeCount))" : ""
                    Label("Legenda automática 1, 2, 3\(suffix)", systemImage: "list.number")
                }

                Button {
                    state.onToggleRelocateMode?()
                } label: {
                    Label(
                        state.isRelocateMode ? "Sair de Arraste a Correção (⌘⇧)" : "Arraste a Correção (⌘⇧+arrastar)",
                        systemImage: "arrow.up.and.down.and.arrow.left.and.right"
                    )
                }

                if state.relocationCount > 0 {
                    Button(role: .destructive) {
                        state.onClearRelocations?()
                    } label: {
                        Label("Limpar realocações (\(state.relocationCount))", systemImage: "trash")
                    }
                }
            }

            Section("Superpoderes de Captura") {
                Button {
                    state.onStitchAdd?()
                } label: {
                    Label("Costura · + outro recorte (⌘+arrastar)", systemImage: "rectangle.stack.badge.plus")
                }

                if state.stitchedCount > 0 {
                    Button(role: .destructive) {
                        state.onStitchClear?()
                    } label: {
                        Label("Limpar costura (\(state.stitchedCount))", systemImage: "xmark.rectangle")
                    }
                }

                Button {
                    state.onToggleGhost?()
                } label: {
                    Label(
                        state.ghostActive ? "Desligar Fantasma (D)" : "Fantasma · comparar antes/depois (D)",
                        systemImage: "square.on.square.intersection.dashed"
                    )
                }
                .disabled(!state.hasGhostReference && !state.ghostActive)

                if state.isWatchingRegion {
                    Button {
                        state.onStopWatch?()
                    } label: {
                        Label("Parar Vigia ativo", systemImage: "eye.slash")
                    }
                } else {
                    Button {
                        state.onStartWatch?()
                    } label: {
                        Label("Vigia · alertar Radar ao mudar (W)", systemImage: "eye.trianglebadge.exclamationmark")
                    }
                }

                Button {
                    state.onProbeElement?()
                } label: {
                    Label("Raio-X · inspecionar elemento AX (X)", systemImage: "scope")
                }

                if state.probeSnapshot != nil {
                    Button {
                        state.onCopyProbeReport?()
                    } label: {
                        Label("Copiar ficha Raio-X", systemImage: "doc.on.clipboard")
                    }
                }
            }
        } label: {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(hasActiveSuperpower ? Color.mint : Color(red: 0.72, green: 0.66, blue: 1.0))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                        .fill(hasActiveSuperpower ? Color.mint.opacity(0.16) : Color.white.opacity(0.065))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                        .strokeBorder(
                            hasActiveSuperpower ? Color.mint.opacity(0.45) : Color.white.opacity(0.12),
                            lineWidth: 0.75
                        )
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 28, height: 28)
        .help("Superpoderes: Extrair, Costura (⌘), Fantasma (D), Vigia (W), Raio-X (X), Mover (⌘⇧)")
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

private struct HUDToolButton: View {
    let symbol: String
    let tooltip: String
    let isActive: Bool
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
        }
        .accessibilityLabel(tooltip)
        .help(tooltip)
    }
}

private struct HUDActionButton: View {
    let symbol: String
    let tooltip: String
    var disabled: Bool = false
    var tint: Color = .white.opacity(0.86)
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
                        .fill(isHovering && !disabled ? MiniBoxTheme.hudHover : Color.white.opacity(0.055))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                        .strokeBorder(
                            isHovering && !disabled ? MiniBoxTheme.hudHairline : Color.clear,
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
        }
        .accessibilityLabel(tooltip)
        .help(tooltip)
    }
}

private struct HUDColorSwatchButton: View {
    let color: Color
    let isSelected: Bool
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
    }
}

private struct HUDStrokePresetButton: View {
    let width: CGFloat
    let isSelected: Bool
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
        .help("Espessura \(width.formatted()) pt ([ e ] ou rolagem)")
    }
}

private struct HUDFillToggleButton: View {
    let isFilled: Bool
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
        }
        .help("Forma cheia (ou segure Option)")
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

    nonisolated private static func recognize(_ image: CGImage) async -> String {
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
