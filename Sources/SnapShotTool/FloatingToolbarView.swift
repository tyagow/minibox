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

    public var onSelectTool: (@MainActor (AnnotationTool) -> Void)?
    public var onSelectColor: (@MainActor (AnnotationColor) -> Void)?
    public var onChangeStrokeWidth: (@MainActor (CGFloat) -> Void)?
    public var onToggleFilled: (@MainActor (Bool) -> Void)?
    public var onUndo: (@MainActor () -> Void)?
    public var onRedo: (@MainActor () -> Void)?
    public var onClear: (@MainActor () -> Void)?
    public var onCopy: (@MainActor () -> Void)?
    public var onSave: (@MainActor () -> Void)?
    public var onPin: (@MainActor () -> Void)?
    public var onAskPrism: (@MainActor () -> Void)?
    public var onSendToTicker: (@MainActor () -> Void)?
    var prumoAvailable = false
    var onPrumo: (() -> Void)?
    var prumoDraft: PrumoDraft?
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
                        tooltip: "Undo (⌘Z)",
                        disabled: !state.canUndo
                    ) {
                        state.onUndo?()
                    }

                    HUDActionButton(
                        symbol: "arrow.uturn.forward",
                        tooltip: "Redo (⌘⇧Z)",
                        disabled: !state.canRedo
                    ) {
                        state.onRedo?()
                    }

                    HUDActionButton(
                        symbol: "trash",
                        tooltip: "Clear All Annotations",
                        disabled: state.annotationCount == 0
                    ) {
                        state.onClear?()
                    }

                    divider

                    HUDActionButton(
                        symbol: "pin.fill",
                        tooltip: "Pin to Screen (⌘P)"
                    ) {
                        state.onPin?()
                    }

                    HUDActionButton(
                        symbol: "square.and.arrow.down",
                        tooltip: "Save PNG (⌘S)"
                    ) {
                        state.onSave?()
                    }

                    HUDActionButton(
                        symbol: "sparkles",
                        tooltip: "Ask Prism (⌘I)",
                        tint: Color(red: 0.64, green: 0.58, blue: 1.0)
                    ) {
                        state.onAskPrism?()
                    }

                    HUDActionButton(
                        symbol: "dot.radiowaves.left.and.right",
                        tooltip: "Enviar pro Ticker",
                        tint: .mint
                    ) {
                        state.onSendToTicker?()
                    }

                    HUDActionButton(
                        symbol: "scope",
                        tooltip: "Prumo · Medir contraste e tamanho",
                        disabled: !state.prumoAvailable,
                        tint: MiniBoxTheme.actionToken(for: .positive).foregroundColor
                    ) {
                        state.onPrumo?()
                    }

                    MiniAppActionButton(
                        "Copy",
                        symbolName: "doc.on.doc.fill",
                        variant: .primary,
                        size: .compact,
                        accent: MiniBoxTheme.vermilion
                    ) {
                        state.onCopy?()
                    }
                    .help("Copy to Clipboard (⌘C or Enter)")

                    HUDActionButton(
                        symbol: "xmark",
                        tooltip: "Cancel (Esc)",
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
                    hudShortcutHint("↵", label: "Copy")
                    hudShortcutHint("⌘I", label: "Prism")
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
        .sheet(item: $state.prumoDraft) { draft in
            PrumoEditor(draft: draft).miniBoxDisplay(.global)
        }
        .sheet(item: $state.tickerDraft) { draft in
            SnapShotTickerPreview(draft: draft)
        }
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
        .help("Stroke width \(width.formatted()) pt ([ / ] or scroll)")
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
        .help("Toggle filled shape (or hold Option)")
    }
}

struct SnapShotTickerDraft: Identifiable {
    let id = UUID()
    let image: CGImage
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
            Label("Enviar pro Ticker", systemImage: "dot.radiowaves.left.and.right")
                .font(.headline)
            if reading {
                ProgressView("Lendo no dispositivo… Você já pode digitar.").controlSize(.small)
            } else {
                Text(text.isEmpty ? "Digite o texto que deseja enviar." : "Revise o texto antes de enviar. A imagem fica neste Mac.")
                    .foregroundStyle(.secondary)
            }
            TextEditor(text: $text)
                .font(.body)
                .focused($editing)
                .onChange(of: text) { reading = false }
                .frame(height: 160)
                .padding(6)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
            HStack {
                if unavailable {
                    Text("Ative o Ticker para enviar.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancelar") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Enviar") {
                    guard SnapShotHandoff.sendToTicker(confirmedText: text) else {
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
        .frame(width: 440)
        .task {
            editing = true
            let recognized = await Self.recognize(draft.image)
            // A slow Vision startup must never replace text entered by hand.
            guard !Task.isCancelled, reading, text.isEmpty else { return }
            text = recognized
            reading = false
        }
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
