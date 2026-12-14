import AppKit
import MiniBoxCore
import SwiftUI

/// Independent floating answer card (`Resposta`) for concise Chat / Center replies in Modo Livre.
struct PrismFluidAnswerView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let preview: String
    let modelLabel: String?
    let onOpenConversation: () -> Void
    let onDismiss: () -> Void
    var onHoverChange: ((Bool) -> Void)? = nil
    var onResizeBegin: () -> Void = {}
    var onResize: (CGRect) -> Void = { _ in }
    var onResizeEnd: (CGRect) -> Void = { _ in }

    @State private var isHovered = false
    @State private var appeared = false
    @State private var copied = false

    private let surface = Color(red: 19 / 255, green: 22 / 255, blue: 30 / 255)
    private let primaryText = Color(red: 237 / 255, green: 241 / 255, blue: 247 / 255)
    private let secondaryText = Color(red: 182 / 255, green: 190 / 255, blue: 203 / 255)
    private let tertiaryText = Color(red: 154 / 255, green: 163 / 255, blue: 178 / 255)
    private let chatAccent = Color(red: 187 / 255, green: 170 / 255, blue: 255 / 255)

    var body: some View {
        let radius = MiniBoxWindowLayout.cornerRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        VStack(alignment: .leading, spacing: metrics.space(10)) {
            HStack(spacing: metrics.space(8)) {
                Circle()
                    .fill(chatAccent)
                    .frame(width: metrics.icon(8), height: metrics.icon(8))
                Text("Chat")
                    .font(metrics.font(12, weight: .semibold))
                    .foregroundStyle(chatAccent)
                if !title.isEmpty {
                    Text("· " + title)
                        .font(metrics.font(12, weight: .medium))
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: metrics.icon(11.5), weight: .semibold))
                        .foregroundStyle(secondaryText)
                        .frame(width: metrics.controlHeight(26), height: metrics.controlHeight(26))
                        .contentShape(Rectangle())
                }
                .help("Dispensar")
                .accessibilityLabel("Dispensar resposta")
            }
            .miniBoxWindowDragHandle()

            ScrollView {
                Text(preview)
                    .font(metrics.font(13.5, weight: .regular))
                    .foregroundStyle(primaryText)
                    .lineSpacing(metrics.space(2))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .scrollBounceBehavior(.basedOnSize)

            HStack(spacing: metrics.space(8)) {
                Button(action: onOpenConversation) {
                    HStack(spacing: metrics.space(5)) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: metrics.icon(11.5), weight: .semibold))
                        Text("Abrir conversa")
                            .font(metrics.font(12, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .foregroundStyle(Color(red: 11 / 255, green: 13 / 255, blue: 18 / 255))
                    .padding(.horizontal, metrics.space(10))
                    .frame(height: metrics.controlHeight(30))
                    .background(chatAccent, in: Capsule())
                }
                .layoutPriority(2)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(preview, forType: .string)
                    copied = true
                } label: {
                    Label(copied ? "Copiado" : "Copiar", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(metrics.font(12, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(copied ? MiniBoxTheme.signalGreen : secondaryText)
                        .padding(.horizontal, metrics.space(9))
                        .frame(height: metrics.controlHeight(30))
                        .background(Color.white.opacity(0.07), in: Capsule())
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                if let modelLabel, !modelLabel.isEmpty {
                    Text(modelLabel)
                        .font(metrics.font(10.5, weight: .medium))
                        .foregroundStyle(tertiaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .padding(metrics.space(15))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(surface, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(isHovered ? 0.22 : 0.12), lineWidth: 1).allowsHitTesting(false))
        .fluidResizeHandles(
            edges: FluidResizeEdge.allEdgesAndCorners,
            minSize: FluidSpatialLayout.minSize(for: .answer),
            maxSize: CGSize(width: 720, height: 560),
            showCornerGrip: true,
            onBegin: onResizeBegin,
            onResize: onResize,
            onEnd: onResizeEnd
        )
        .scaleEffect(appeared || reduceMotion ? 1.0 : 0.98)
        .opacity(appeared || reduceMotion ? 1.0 : 0.01)
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.easeOut(duration: 0.16)) { appeared = true }
            }
        }
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.1)) { isHovered = hovering }
            onHoverChange?(hovering)
        }
        .environment(\.colorScheme, .dark)
        .buttonStyle(.plain)
        .miniBoxDisplay(store: .shared, editing: false, showsToast: false)
    }
}

/// Presents out-of-sight Chat / Center answers as passive floating `Resposta` panels in Modo Livre without stealing focus.
@MainActor
final class PrismFluidAnswerPresenter {
    static let shared = PrismFluidAnswerPresenter()

    private let scene: FluidSceneCoordinator
    private var autoHideTask: Task<Void, Never>?
    private var isInteracting = false

    init(scene: FluidSceneCoordinator = .shared) {
        self.scene = scene
    }

    func present(
        title: String,
        answerText: String,
        modelLabel: String? = nil,
        onOpenConversation: @escaping @MainActor () -> Void
    ) {
        guard NSApp != nil else { return }
        let cleaned = Self.cleanPreview(answerText)
        guard !cleaned.isEmpty else { return }

        let visible = activeVisibleFrame()
        let scale = MiniBoxDisplayScale.shared.metrics
        let size = FluidSpatialLayout.preferredAnswerSize(characterCount: cleaned.count, scale: scale, in: visible)
        let anchor = scene.frame(for: .reading) ?? scene.frame(for: .strip)
        let occupied = scene.occupiedFrames(excluding: [.answer])
        let target = FluidSpatialLayout.solveAnswerFrame(anchor: anchor, occupied: occupied, preferredSize: size, in: visible)

        let view = PrismFluidAnswerView(
            title: String(title.prefix(42)),
            preview: cleaned,
            modelLabel: modelLabel,
            onOpenConversation: { [weak self] in
                self?.dismiss()
                onOpenConversation()
            },
            onDismiss: { [weak self] in
                self?.dismiss()
            },
            onHoverChange: { [weak self] hovering in
                self?.isInteracting = hovering
                if hovering { self?.autoHideTask?.cancel() }
                else { self?.scheduleAutoHide() }
            },
            onResizeBegin: { [weak self] in
                self?.isInteracting = true
                self?.autoHideTask?.cancel()
                self?.scene.beginResize(role: .answer)
            },
            onResize: { [weak self] frame in
                self?.scene.continueResize(role: .answer, frame: frame)
            },
            onResizeEnd: { [weak self] frame in
                self?.isInteracting = false
                self?.scene.endResize(role: .answer, frame: frame)
            }
        )

        scene.upsert(
            role: .answer,
            targetFrame: target,
            bloomFrom: anchor,
            focusPolicy: .passive,
            accessibilityTitle: "Chat — Resposta",
            isProtected: false,
            profile: .bloom,
            content: view
        )
        scheduleAutoHide()
    }

    private func scheduleAutoHide() {
        autoHideTask?.cancel()
        autoHideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            guard !Task.isCancelled, let self, !self.isInteracting else { return }
            self.dismiss()
        }
    }

    func dismiss(immediate: Bool = false) {
        autoHideTask?.cancel()
        autoHideTask = nil
        let anchor = scene.frame(for: .strip)
        scene.dismiss(role: .answer, retractTo: anchor, immediate: immediate)
    }

    static func cleanPreview(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let collapsed = trimmed
            .replacingOccurrences(of: "\n\n+", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
        if collapsed.count <= 280 { return collapsed }
        return String(collapsed.prefix(277)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    private func activeVisibleFrame() -> CGRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        return screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }
}
