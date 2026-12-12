import AppKit
import MiniBoxCore
import SwiftUI

@MainActor
public final class PinnedImageManager {
    public static let shared = PinnedImageManager()
    private var panels: [UUID: NSPanel] = [:]

    private init() {}

    public func pin(image: CGImage, initialScreenRect: NSRect) {
        let id = UUID()
        let maxW = max(120, min(initialScreenRect.width, 1200))
        let maxH = max(80, min(initialScreenRect.height, 900))
        let rect = NSRect(
            x: initialScreenRect.origin.x,
            y: initialScreenRect.origin.y,
            width: maxW,
            height: maxH
        )

        let panel = PinnedPanel(
            contentRect: rect,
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

        let nsImage = NSImage(cgImage: image, size: NSSize(width: rect.width, height: rect.height))
        let view = PinnedImageView(
            nsImage: nsImage,
            onCopy: {
                ScreenCaptureService.copyToClipboard(image)
                ToastHUD.shared.show(
                    title: "Copied Pinned Capture",
                    subtitle: "\(image.width) × \(image.height) px"
                )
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
    let nsImage: NSImage
    let onCopy: () -> Void
    let onClose: () -> Void

    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(hovering ? 0.55 : 0.25), lineWidth: 1.5)
                )

            if hovering {
                HStack(spacing: 6) {
                    Button(action: onCopy) {
                        Image(systemName: "doc.on.doc.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.black.opacity(0.75)))
                    }
                    .buttonStyle(.plain)
                    .help("Copy to Clipboard")

                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.red.opacity(0.85)))
                    }
                    .buttonStyle(.plain)
                    .help("Close Pin")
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
            Button("Copy to Clipboard", action: onCopy)
            Divider()
            Button("Close", action: onClose)
        }
    }
}
