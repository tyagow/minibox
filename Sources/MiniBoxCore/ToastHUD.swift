import AppKit
import SwiftUI

@MainActor
public final class ToastHUD {
    public static let shared = ToastHUD()

    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    private init() {}

    public func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        generation &+= 1
        panel?.orderOut(nil)
    }

    public func show(
        title: String,
        subtitle: String? = nil,
        symbolName: String = "checkmark.circle.fill",
        accent: Color = MiniBoxTheme.signalGreen,
        duration: TimeInterval? = nil,
        actionTitle: String? = nil,
        onAction: (@MainActor () -> Void)? = nil
    ) {
        guard NSApp != nil else { return }

        dismissTask?.cancel()
        panel?.orderOut(nil)
        generation &+= 1
        let activeGen = generation

        let hasAction = (actionTitle?.isEmpty == false) && onAction != nil
        let effectiveDuration = duration ?? (hasAction ? 4.4 : 1.7)

        let actionHandler: (@MainActor () -> Void)?
        if let onAction, hasAction {
            actionHandler = { @MainActor [weak self] in
                self?.dismiss()
                onAction()
            }
        } else {
            actionHandler = nil
        }

        let contentView = ToastHUDView(
            title: title,
            subtitle: subtitle,
            symbolName: symbolName,
            accent: accent,
            actionTitle: hasAction ? actionTitle : nil,
            onAction: actionHandler
        )

        let hosting = NSHostingView(rootView: contentView)
        let fittingSize = hosting.fittingSize
        let visibleFrame = Self.activeScreen()?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let size = NSSize(width: min(visibleFrame.width - 24, max(220, fittingSize.width)),
                          height: max(46, fittingSize.height))
        let origin = NSPoint(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.minY + 64
        )

        // minibox-audit:ignore APPKIT-004 -- Transient toast passes clicks through except for its optional action
        let hudPanel = NSPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hudPanel.isOpaque = false
        hudPanel.backgroundColor = .clear
        hudPanel.hasShadow = true
        hudPanel.hidesOnDeactivate = false
        hudPanel.level = .statusBar
        hudPanel.ignoresMouseEvents = !hasAction
        hudPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hudPanel.contentView = hosting
        hudPanel.alphaValue = 0
        hudPanel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            hudPanel.animator().alphaValue = 1
        }

        self.panel = hudPanel

        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(effectiveDuration))
            guard !Task.isCancelled, let self, self.generation == activeGen, let currentPanel = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                currentPanel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.generation == activeGen else { return }
                    currentPanel.orderOut(nil)
                }
            })
        }
    }

    private static func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
    }
}

private struct ToastHUDView: View {
    let title: String
    let subtitle: String?
    let symbolName: String
    let accent: Color
    let actionTitle: String?
    let onAction: (@MainActor () -> Void)?

    @State private var hoveringAction = false

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                Circle()
                    .fill(accent.opacity(0.18))
                    .frame(width: 26, height: 26)
                Image(systemName: symbolName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                }
            }

            if let actionTitle, let onAction {
                Button {
                    onAction()
                } label: {
                    Text(actionTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(accent.opacity(hoveringAction ? 0.92 : 0.72))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { hoveringAction = $0 }
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, actionTitle != nil ? 10 : 18)
        .padding(.vertical, 9)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                MiniBoxTheme.hudFill.opacity(0.74)
            }
            .clipShape(Capsule(style: .continuous))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
        )
    }
}
