import AppKit
import Carbon.HIToolbox
import MiniBoxCore
import SwiftUI

/// Click, press the new keys. Esc keeps the old ones, Delete leaves the action without a shortcut.
struct ShortcutRecorderView: View {
    let hotkey: HotkeyDescriptor?
    let defaultHotkey: HotkeyDescriptor?
    var conflictCheck: ((HotkeyDescriptor) -> String?)?
    var isRegisteredCheck: (() -> Bool)?
    let onChange: (HotkeyDescriptor?) -> Void
    let onReset: () -> Void
    @Environment(\.miniboxScale) private var scale
    @State private var monitor: Any?

    private var isRecording: Bool { monitor != nil }

    var body: some View {
        HStack(spacing: 4) {
            if hotkey != defaultHotkey, !isRecording {
                Button(action: onReset) { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(SettingsButtonStyle(kind: .quiet))
                    .miniBoxIconLabel(name: "Voltar para \(defaultHotkey?.displayString ?? "sem atalho")")
            }
            Button { isRecording ? stop() : start() } label: {
                Text(isRecording ? "Aperte as teclas…" : hotkey?.displayString ?? "Criar")
                    .monospacedDigit().frame(minWidth: 58 * scale.text)
            }
            .buttonStyle(SettingsButtonStyle(kind: isRecording ? .go : .normal))
            .help(isRecording ? "Esc deixa como está. Apagar tira o atalho." : "Clique e aperte as teclas novas")
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        HotkeyManager.shared.setSuspended(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            record(event)
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        HotkeyManager.shared.setSuspended(false)
    }

    private func record(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (Int(event.keyCode), modifiers.isEmpty) {
        case (kVK_Escape, true): return stop()
        case (kVK_Delete, true), (kVK_ForwardDelete, true):
            stop()
            return onChange(nil)
        case (_, true): return NSSound.beep()
        default: break
        }
        let keys = HotkeyDescriptor(keyCode: event.keyCode, modifierFlags: modifiers)
        stop()
        if let owner = conflictCheck?(keys) {
            return warn("\(keys.displayString) já abre outra coisa", "É o atalho de “\(owner)”. Escolha outras teclas.")
        }
        onChange(keys)
        if isRegisteredCheck?() == false { warn("Outro programa já usa \(keys.displayString)", "Escolha outras teclas.") }
    }

    private func warn(_ title: String, _ detail: String) {
        NSSound.beep()
        ToastHUD.shared.show(title: title, subtitle: detail, symbolName: "exclamationmark.triangle.fill", accent: MiniBoxTheme.signalAmber)
    }
}
