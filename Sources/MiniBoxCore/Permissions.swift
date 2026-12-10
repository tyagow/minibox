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
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Screen Recording Permission Required"
        alert.informativeText = """
        MiniBox needs macOS Screen Recording permission to capture your screen.

        1. Click "Open System Settings"
        2. Enable MiniBox under Screen & System Audio Recording
        3. If MiniBox was already listed from an older build, remove it with "-" and re-add /Applications/MiniBox.app (or toggle OFF then ON)
        4. Relaunch MiniBox if macOS prompts you to
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            openScreenRecordingSettings()
        }
    }
}
