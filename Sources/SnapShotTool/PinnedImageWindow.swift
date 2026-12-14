import AppKit
import MiniBoxCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public final class PinnedImageManager {
    public static let shared = PinnedImageManager()
    private var panels: [UUID: NSPanel] = [:]

    private init() {}

    public func pin(image: CGImage, initialScreenRect: NSRect) {
        let id = UUID()
        let center = NSPoint(x: initialScreenRect.midX, y: initialScreenRect.midY)
        let hostScreen = NSScreen.screens.first(where: { $0.frame.contains(center) })
            ?? NSScreen.screens.first(where: { $0.frame.intersects(initialScreenRect) })
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let displayID = hostScreen?.displayID ?? CGMainDisplayID()
        SnapshotReferenceStore.shared.record(image: image, sourceRect: initialScreenRect, displayID: displayID)
        let maxW = max(120, min(initialScreenRect.width, 1200))
        let maxH = max(80, min(initialScreenRect.height, 900))
        let rect = NSRect(
            x: initialScreenRect.origin.x,
            y: initialScreenRect.origin.y,
            width: maxW,
            height: maxH
        )

        let panel = PinnedPanel(
            contentRect: hostScreen.map { FluidSpatialLayout.clamp(rect, to: $0.visibleFrame, margin: 0) } ?? rect,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 80, height: 60)

        let view = PinnedImageView(
            image: image,
            onSave: { [weak panel] in
                guard let panel else { return }
                let save = NSSavePanel()
                save.allowedContentTypes = [.png]
                save.nameFieldStringValue = ScreenCaptureService.defaultFilename()
                save.beginSheetModal(for: panel) { response in
                    guard response == .OK, let url = save.url else { return }
                    do {
                        try ScreenCaptureService.savePNG(image, to: url)
                    } catch {
                        ToastHUD.shared.show(title: "Não consegui salvar", subtitle: error.localizedDescription)
                    }
                }
            },
            onClose: { [weak self] in
                self?.close(id: id)
            }
        )

        panel.contentView = NSHostingView(rootView: view)
        MiniBoxWindowDragInstaller.install(on: panel)
        panel.orderFrontRegardless()
        panels[id] = panel
    }

    public func close(id: UUID) {
        panels[id]?.orderOut(nil)
        panels.removeValue(forKey: id)
    }

    public func closeAll() {
        for (_, panel) in panels {
            panel.orderOut(nil)
        }
        panels.removeAll()
    }
}

private final class PinnedPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private struct PinnedImageView: View {
    // Only the displayed image scales. All actions consume the original pixels.
    let image: CGImage
    let onSave: () -> Void
    let onClose: () -> Void

    @State private var hovering = false
    @State private var draft: SnapShotTickerDraft?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(decorative: image, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(hovering ? 0.55 : 0.25), lineWidth: 1.5)
                )

            if hovering {
                HStack(spacing: 5) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 5) {
                            action("sparkles", "Perguntar ao Chat") { SnapShotHandoff.askPrism(image) }
                            action("dot.radiowaves.left.and.right", "Mandar ao Radar", sendToTicker)
                            action("doc.on.doc.fill", "Copiar", copy)
                            action("square.and.arrow.down", "Salvar PNG", onSave)
                        }
                        .fixedSize()
                        Menu { actions } label: {
                            icon("ellipsis")
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .frame(width: 24)
                        .miniBoxTooltip("Mais ações").accessibilityLabel("Mais ações")
                    }
                    action("xmark", "Fechar", onClose)
                }
                .padding(8)
                .transition(.opacity)
            }
        }
        .miniBoxWindowDragHandle()
        .onHover { isHovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                hovering = isHovering
            }
        }
        .contextMenu {
            actions
            Divider()
            Button("Fechar", action: onClose)
        }
        .sheet(item: $draft) { SnapShotTickerPreview(draft: $0) }
    }

    @ViewBuilder private var actions: some View {
        Button("Perguntar ao Chat") { SnapShotHandoff.askPrism(image) }
        Button("Mandar ao Radar", action: sendToTicker)
        Button("Copiar", action: copy)
        Button("Salvar PNG…", action: onSave)
    }

    private func sendToTicker() {
        draft = SnapShotTickerDraft(image: image) {}
    }

    private func copy() {
        let copied = ScreenCaptureService.copyToClipboard(image)
        ToastHUD.shared.show(
            title: copied ? "Captura copiada" : "Não consegui copiar",
            subtitle: "\(image.width) × \(image.height) px"
        )
    }

    private func action(_ symbol: String, _ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) { icon(symbol) }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .miniBoxTooltip(title)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(Circle().fill(symbol == "xmark" ? Color.red.opacity(0.85) : Color.black.opacity(0.75)))
    }
}
