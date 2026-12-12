import AppKit
import ApplicationServices
import CoreGraphics

@MainActor
public enum Permissions {
    /// Accessibility trust is needed to synthesize global paste (⌘V) into the active app.
    public static var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    public static func requestAccessibilityPermission() -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Status-only check. macOS may require an app relaunch after the user changes this grant.
    public static var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Safe to call when opening a view or regaining focus. Enumerating ScreenCaptureKit content
    /// can request permission, so leave it to explicit capture actions.
    public static func checkScreenRecordingAccess() async -> Bool {
        hasScreenRecordingPermission
    }

    @discardableResult
    public static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    public static func showScreenRecordingAlert() {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Falta a permissão para gravar a tela"
        alert.informativeText = """
        O MiniBox precisa dela para capturar a tela.

        1. Clique em “Abrir os Ajustes do Sistema”
        2. Ligue o MiniBox em Gravação da Tela e do Áudio do Sistema
        3. Se ele já estava ligado e não funciona, desligue e ligue de novo
        4. Reabra o MiniBox se o macOS pedir
        """
        alert.addButton(withTitle: "Abrir os Ajustes do Sistema")
        alert.addButton(withTitle: "Depois")
        alert.window.showHere()

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            openScreenRecordingSettings()
        }
    }
}
