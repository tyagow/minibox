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
        let maxW = max(184, min(initialScreenRect.width, 1200))
        let maxH = max(80, min(initialScreenRect.height, 900)) + 40
        let rect = NSRect(
            x: initialScreenRect.origin.x,
            y: initialScreenRect.origin.y,
            width: maxW,
            height: maxH
        )

        let panel = PinnedPanel(
            contentRect: rect,
            styleMask: MiniBoxWindowPolicy.panelStyle,
            backing: .buffered,
            defer: false
        )
        panel.title = "Captura fixada"
        MiniBoxWindowShellHost.prepare(panel)
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onClose = { [weak self] in self?.panels[id] = nil }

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

        let host = NSHostingView(rootView: MiniBoxScaledRoot(view))
        host.sizingOptions = []
        panel.contentView = host
        MiniBoxWindowPolicy.shared.install(panel, minimum: CGSize(width: 184, height: 144))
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
    var onClose: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func close() {
        onClose?()
        super.close()
    }
}

struct PinnedImageView: View {
    // Only the displayed image scales. All actions consume the original pixels.
    let image: CGImage
    let onSave: () -> Void
    let onClose: () -> Void

    @State private var draft: SnapShotTickerDraft?

    var body: some View {
        VStack(spacing: 0) {
            Image(decorative: image, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: MiniBoxWindowLayout.cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBoxWindowLayout.cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.25), lineWidth: 1.5)
                )

            HStack(spacing: 5) {
                action("sparkles", "Perguntar ao Chat") { SnapShotHandoff.askPrism(image) }
                action("dot.radiowaves.left.and.right", "Mandar ao Radar", sendToTicker)
                action("doc.on.doc.fill", "Copiar", copy)
                action("square.and.arrow.down", "Salvar PNG", onSave)
                action("xmark", "Fechar", onClose)
            }
            .frame(height: 40)
        }
        .miniBoxWindowDragHandle()
        .contextMenu {
            actions
            Divider()
            Button("Fechar", action: onClose)
        }
        .miniBoxWindowShell(.system)
        .sheet(item: $draft) { SnapShotTickerPreview(draft: $0).miniBoxPopoverGlass() }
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
            .miniBoxIconLabel(name: title)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))  // fixed: glyph fills a 28 pt button
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(Circle().fill(symbol == "xmark" ? MiniBoxTheme.actionToken(for: .destructiveSolid).backgroundColor : Color.black.opacity(0.82)))
    }
}
