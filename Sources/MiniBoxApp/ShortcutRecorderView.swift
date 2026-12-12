import AppKit
import Carbon.HIToolbox
import MiniBoxCore
import SwiftUI

struct ShortcutRecorderView: View {
    @Environment(\.miniboxScale) private var metrics
    let hotkey: HotkeyDescriptor?
    let defaultHotkey: HotkeyDescriptor?
    let conflictCheck: ((HotkeyDescriptor) -> String?)?
    let isRegisteredCheck: (() -> Bool)?
    let onChange: (HotkeyDescriptor?) -> Void
    let onReset: () -> Void

    init(
        hotkey: HotkeyDescriptor?,
        defaultHotkey: HotkeyDescriptor?,
        conflictCheck: ((HotkeyDescriptor) -> String?)? = nil,
        isRegisteredCheck: (() -> Bool)? = nil,
        onChange: @escaping (HotkeyDescriptor?) -> Void,
        onReset: @escaping () -> Void
    ) {
        self.hotkey = hotkey
        self.defaultHotkey = defaultHotkey
        self.conflictCheck = conflictCheck
        self.isRegisteredCheck = isRegisteredCheck
        self.onChange = onChange
        self.onReset = onReset
    }

    @State private var isRecording = false
    @State private var isHoveringRow = false
    @State private var isHoveringPill = false
    @State private var isHoveringReset = false
    @State private var isHoveringClear = false
    @State private var recordingPulse = false
    @State private var monitor: Any?
    @State private var didSuspendHotkeys = false

    var body: some View {
        HStack(spacing: MiniBoxTheme.spaceXS) {
            if hotkey != defaultHotkey {
                Button {
                    stopRecording()
                    onReset()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: metrics.icon(10), weight: .semibold))
                        .foregroundStyle(isHoveringReset ? Color.primary : Color.secondary)
                        .frame(width: metrics.icon(22), height: metrics.icon(22))
                        .background(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous)
                                .fill(isHoveringReset ? MiniBoxTheme.subtleHover : MiniBoxTheme.subtleFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous)
                                .strokeBorder(
                                    isHoveringReset ? MiniBoxTheme.hairlineStrong : MiniBoxTheme.hairline,
                                    lineWidth: 0.75
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(MiniBoxTheme.hoverAnimation) {
                        isHoveringReset = hovering
                    }
                }
                .help("Reset to default (\(defaultHotkey?.displayString ?? "None"))")
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }

            Button {
                toggleRecording()
            } label: {
                HStack(spacing: 5) {
                    if isRecording {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 5.5, height: 5.5)
                            .opacity(recordingPulse ? 0.35 : 1.0)
                    }
                    Text(buttonLabel)
                        .font(metrics.font(11, weight: .semibold, design: .monospaced))
                        .fixedSize()
                }
                .foregroundStyle(pillForeground)
                .frame(minWidth: metrics.space(86))
                .padding(.horizontal, metrics.space(10))
                .padding(.vertical, metrics.space(4.5))
                .background(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM - 1, style: .continuous)
                        .fill(pillBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM - 1, style: .continuous)
                        .strokeBorder(pillBorder, lineWidth: isRecording ? 1.0 : 0.8)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM + 1, style: .continuous)
                        .stroke(MiniBoxTheme.vermilion.opacity(isRecording ? 0.28 : 0), lineWidth: 2.5)
                        .padding(-1.5)
                )
                .shadow(
                    color: Color.black.opacity(isRecording ? 0.20 : 0.06),
                    radius: isRecording ? 3 : 0.5,
                    y: 1
                )
                .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM - 1, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(MiniBoxTheme.hoverAnimation) {
                    isHoveringPill = hovering
                }
            }
            .help(isRecording ? "Press a modifier + key (Esc to cancel)" : "Click to record a new global shortcut")

            if hotkey != nil {
                Button {
                    stopRecording()
                    onChange(nil)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: metrics.icon(9), weight: .bold))
                        .foregroundStyle(isHoveringClear ? Color.primary : Color.secondary)
                        .frame(width: metrics.icon(20), height: metrics.icon(20))
                        .background(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous)
                                .fill(isHoveringClear ? MiniBoxTheme.subtleHover : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous))
                }
                .buttonStyle(.plain)
                .opacity(isHoveringRow || isRecording ? 0.92 : 0.32)
                .onHover { hovering in
                    withAnimation(MiniBoxTheme.hoverAnimation) {
                        isHoveringClear = hovering
                    }
                }
                .help("Clear shortcut")
            }
        }
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHoveringRow = hovering
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private var pillForeground: Color {
        if isRecording { return .white }
        if hotkey == nil { return isHoveringPill ? Color.primary.opacity(0.8) : Color.secondary }
        return Color.primary.opacity(isHoveringPill ? 0.96 : 0.86)
    }

    private var pillBackground: Color {
        if isRecording { return MiniBoxTheme.vermilion }
        return isHoveringPill ? Color.primary.opacity(0.10) : Color.primary.opacity(0.055)
    }

    private var pillBorder: Color {
        if isRecording { return Color.white.opacity(0.24) }
        return isHoveringPill ? MiniBoxTheme.hairlineStrong : MiniBoxTheme.hairline
    }

    private var buttonLabel: String {
        if isRecording { return "Type keys…" }
        guard let raw = hotkey?.displayString else { return "Record" }
        return KeycapPill.spacedSymbols(raw)
    }

    private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        withAnimation(MiniBoxTheme.hoverAnimation) {
            isRecording = true
        }
        recordingPulse = false
        withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
            recordingPulse = true
        }
        if !didSuspendHotkeys {
            HotkeyManager.shared.setSuspended(true)
            didSuspendHotkeys = true
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }

            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            guard !modifiers.isEmpty else {
                NSSound.beep()
                return nil
            }

            let descriptor = HotkeyDescriptor(keyCode: event.keyCode, modifierFlags: modifiers)
            stopRecording()

            if let conflictOwner = conflictCheck?(descriptor) {
                NSSound.beep()
                ToastHUD.shared.show(
                    title: "Shortcut Already Used",
                    subtitle: "\(KeycapPill.spacedSymbols(descriptor.displayString)) is assigned to \(conflictOwner)",
                    symbolName: "exclamationmark.triangle.fill",
                    accent: MiniBoxTheme.signalAmber
                )
                return nil
            }

            onChange(descriptor)
            let active = isRegisteredCheck?() ?? true
            if active {
                ToastHUD.shared.show(
                    title: "Shortcut Updated",
                    subtitle: KeycapPill.spacedSymbols(descriptor.displayString),
                    symbolName: "command",
                    accent: MiniBoxTheme.signalGreen
                )
            } else {
                ToastHUD.shared.show(
                    title: "Shortcut Reserved by macOS",
                    subtitle: "\(KeycapPill.spacedSymbols(descriptor.displayString)) could not be registered — try another combo",
                    symbolName: "exclamationmark.triangle.fill",
                    accent: MiniBoxTheme.signalAmber
                )
            }
            return nil
        }
    }

    private func stopRecording() {
        withAnimation(MiniBoxTheme.hoverAnimation) {
            isRecording = false
            recordingPulse = false
        }
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if didSuspendHotkeys {
            HotkeyManager.shared.setSuspended(false)
            didSuspendHotkeys = false
        }
    }
}
