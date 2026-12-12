import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

public struct IngestedText: Equatable, Sendable {
    public let text: String
    public let sourceAppName: String
    public let method: String
    public let imagePNGData: Data?
    public let imagePixelSize: CGSize?

    public init(
        text: String,
        sourceAppName: String,
        method: String,
        imagePNGData: Data? = nil,
        imagePixelSize: CGSize? = nil
    ) {
        self.text = text
        self.sourceAppName = sourceAppName
        self.method = method
        self.imagePNGData = imagePNGData
        self.imagePixelSize = imagePixelSize
    }

    public var hasImage: Bool {
        if let data = imagePNGData, !data.isEmpty {
            return true
        }
        return false
    }

    public var wordCount: Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    public var charCount: Int {
        text.count
    }
}

@MainActor
public enum SelectedTextIngestor {
    /// Captures the currently selected text from the frontmost macOS application.
    /// 1. Attempts direct Accessibility (`AXSelectedText`) with zero clipboard side-effects.
    /// 2. Falls back to saving clipboard → synthetic `⌘C` → reading selection → restoring clipboard.
    public static func captureSelectedText() async -> IngestedText? {
        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.localizedName ?? "Active App"

        if let axText = readViaAccessibility(), !axText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return IngestedText(text: axText, sourceAppName: appName, method: "Accessibility")
        }

        if let copyText = await readViaTemporaryCopy(), !copyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return IngestedText(text: copyText, sourceAppName: appName, method: "Selection Copy")
        }

        return nil
    }

    /// Checks the clipboard type only. The text is read after the user asks for it.
    static var clipboardHasText: Bool { NSPasteboard.general.availableType(from: [.string]) != nil }

    public static func captureClipboardText() -> IngestedText? {
        guard let str = NSPasteboard.general.string(forType: .string),
              !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return IngestedText(text: str, sourceAppName: "Clipboard", method: "Clipboard")
    }

    private static func readViaAccessibility() -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let focusStatus = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )
        guard focusStatus == .success, let focused = focusedRef else { return nil }

        var selectedRef: CFTypeRef?
        let selStatus = AXUIElementCopyAttributeValue(
            focused as! AXUIElement,
            kAXSelectedTextAttribute as CFString,
            &selectedRef
        )
        guard selStatus == .success, let text = selectedRef as? String else { return nil }
        return text
    }

    private static func readViaTemporaryCopy() async -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let pasteboard = NSPasteboard.general
        let priorChangeCount = pasteboard.changeCount
        let priorString = pasteboard.string(forType: .string)

        // Small wait so trigger modifiers clear before synthetic Cmd+C
        try? await Task.sleep(for: .milliseconds(70))
        postSyntheticCopy()
        try? await Task.sleep(for: .milliseconds(120))

        guard pasteboard.changeCount != priorChangeCount else {
            return nil
        }
        let captured = pasteboard.string(forType: .string)

        // Restore prior text clipboard cleanly so user's clipboard isn't clobbered
        if let priorString {
            pasteboard.clearContents()
            pasteboard.setString(priorString, forType: .string)
        }
        return captured
    }

    private static func postSyntheticCopy() {
        let source = CGEventSource(stateID: .privateState)
        let keyCode = CGKeyCode(kVK_ANSI_C)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
