import AppKit
import Carbon.HIToolbox
import MiniBoxCore
import SwiftUI

@MainActor
public final class SnapShotMiniApp: MiniApp {
    public static let pasteLastActionID = "snapshot.paste-last"
    public static let galleryActionID = "snapshot.gallery"

    public let id = "snapshot"
    public let name = "SnapShot"
    public let tagline = "Flameshot-style region capture, annotations, pixelate redaction, auto-save gallery & clipboard copy."
    public let symbolName = "viewfinder.rectangular"
    public let accentColor = Color(red: 1.0, green: 0.34, blue: 0.25)
    public let category: MiniAppCategory = .capture
    public let defaultHotkey: HotkeyDescriptor? = .cmdShiftX

    private let overlayController = CaptureOverlayController()
    private var galleryWindow: NSWindow?
    private var lastCapturedImage: CGImage?
    private var hasPromptedAccessibilityThisSession = false

    public init() {
        SnapShotPreferences.registerDefaults()
        _ = SnapShotStorage.shared
        overlayController.onCaptureCompleted = { [weak self] image in
            self?.lastCapturedImage = image
        }
        MiniBoxHandoff.shared.onRequestScreenCapture = { [weak self] in
            self?.captureRegion()
        }

        MiniBoxMCPRegistry.shared.register(
            MiniBoxMCPTool(
                name: "snapshot_latest",
                ownerAppID: "snapshot",
                description: "List the user's most recent saved SnapShot screenshots (file paths, dimensions, timestamps) so AI agents can inspect or read the latest capture.",
                inputSchemaJSON: #"{"type":"object","properties":{"limit":{"type":"integer","description":"Maximum screenshots to return (default 5, max 20)."}}}"#
            ) { argsJSON in
                let args = MiniBoxMCPRegistry.decodeArguments(argsJSON)
                let limit = min(20, max(1, (args["limit"] as? Int) ?? 5))
                SnapShotStorage.shared.reload()
                let items = Array(SnapShotStorage.shared.items.prefix(limit))
                let iso = ISO8601DateFormatter()
                let rows: [[String: Any]] = items.map { shot in
                    [
                        "filename": shot.filename,
                        "path": shot.url.path,
                        "width": shot.pixelWidth,
                        "height": shot.pixelHeight,
                        "created_at": iso.string(from: shot.createdAt)
                    ]
                }
                let payload: [String: Any] = [
                    "folder": SnapShotStorage.shared.folderURL.path,
                    "count": rows.count,
                    "screenshots": rows
                ]
                if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]),
                   let str = String(data: data, encoding: .utf8) {
                    return (str, false)
                }
                return ("{\"screenshots\":[]}", false)
            }
        )
    }

    public var additionalShortcuts: [MiniAppShortcutAction] {
        [
            MiniAppShortcutAction(
                id: Self.pasteLastActionID,
                title: "Paste Last Screenshot",
                symbolName: "doc.on.clipboard.fill",
                defaultHotkey: .ctrlShiftV
            ) { [weak self] in
                self?.pasteLastScreenshot()
            },
            MiniAppShortcutAction(
                id: Self.galleryActionID,
                title: "Open SnapShot Gallery",
                symbolName: "photo.stack.fill",
                defaultHotkey: .ctrlShiftG
            ) { [weak self] in
                self?.openGallery()
            }
        ]
    }

    public var menuActions: [MiniAppMenuAction] {
        let count = SnapShotStorage.shared.items.count
        return [
            MiniAppMenuAction(
                id: "snapshot.region",
                title: "Capture Region & Annotate",
                symbolName: "crop"
            ) { [weak self] in
                self?.captureRegion()
            },
            MiniAppMenuAction(
                id: Self.pasteLastActionID,
                title: "Paste Last Screenshot",
                symbolName: "doc.on.clipboard.fill"
            ) { [weak self] in
                self?.pasteLastScreenshot()
            },
            MiniAppMenuAction(
                id: Self.galleryActionID,
                title: count > 0 ? "Screenshots Gallery (\(count))" : "Screenshots Gallery",
                symbolName: "photo.stack"
            ) { [weak self] in
                self?.openGallery()
            },
            MiniAppMenuAction(
                id: "snapshot.fullscreen",
                title: "Capture Full Screen & Annotate",
                symbolName: "rectangle.dashed"
            ) { [weak self] in
                self?.captureFullScreen()
            },
            MiniAppMenuAction(
                id: "snapshot.openFolder",
                title: "Open Screenshots Folder in Finder",
                symbolName: "folder.fill"
            ) {
                SnapShotStorage.shared.openFolderInFinder()
            }
        ]
    }

    public func triggerPrimaryAction() {
        captureRegion()
    }

    public func captureRegion() {
        syncOverlaySettings()
        overlayController.beginCapture(
            preselectFullScreen: false,
            showsCursor: UserDefaults.standard.bool(forKey: SnapShotPreferences.showsCursorKey)
        )
    }

    public func captureFullScreen() {
        syncOverlaySettings()
        overlayController.beginCapture(
            preselectFullScreen: true,
            showsCursor: UserDefaults.standard.bool(forKey: SnapShotPreferences.showsCursorKey)
        )
    }

    /// Loads the latest captured screenshot, places it on the clipboard, and pastes it (`⌘V`)
    /// directly into the active app (falling back cleanly to clipboard-only if Accessibility isn't granted yet).
    public func pasteLastScreenshot() {
        SnapShotStorage.shared.reload()

        let resolved: (image: CGImage, label: String)?
        if let newest = SnapShotStorage.shared.items.first,
           let cg = SnapShotStorage.shared.loadCGImage(for: newest) {
            resolved = (cg, newest.filename)
        } else if let inMemory = lastCapturedImage {
            resolved = (inMemory, "\(inMemory.width) × \(inMemory.height) px")
        } else {
            resolved = nil
        }

        guard let (image, label) = resolved else {
            ToastHUD.shared.show(
                title: "No Screenshots Yet",
                subtitle: "Take a screenshot first with ⌘⇧X",
                symbolName: "photo.badge.exclamationmark",
                accent: .orange
            )
            return
        }

        ScreenCaptureService.copyToClipboard(image)

        if Permissions.hasAccessibilityPermission {
            Task { @MainActor in
                // Brief settle delay so pasteboard updates and trigger modifiers clear
                try? await Task.sleep(for: .milliseconds(120))
                Self.postSyntheticPaste()
                ToastHUD.shared.show(
                    title: "Pasted Last Screenshot",
                    subtitle: label,
                    symbolName: "doc.on.clipboard.fill",
                    accent: .green
                )
            }
        } else {
            if !hasPromptedAccessibilityThisSession {
                hasPromptedAccessibilityThisSession = true
                _ = Permissions.requestAccessibilityPermission()
            }
            ToastHUD.shared.show(
                title: "Copied Last Screenshot — Press ⌘V",
                subtitle: "Grant Accessibility in Settings for instant auto-paste",
                symbolName: "doc.on.clipboard.fill",
                accent: .blue,
                duration: 2.6
            )
        }
    }

    public func annotateExisting(_ item: SavedScreenshot) {
        guard let cg = SnapShotStorage.shared.loadCGImage(for: item) else { return }
        galleryWindow?.orderOut(nil)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            self?.syncOverlaySettings()
            self?.overlayController.beginAnnotating(existingImage: cg)
        }
    }

    public func openGallery() {
        SnapShotStorage.shared.reload()
        if let existing = galleryWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let view = SnapShotGalleryView(
            storage: .shared,
            onNewCapture: { [weak self] in
                self?.galleryWindow?.orderOut(nil)
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(160))
                    self?.captureRegion()
                }
            },
            onReannotate: { [weak self] item in
                guard let self, let cg = SnapShotStorage.shared.loadCGImage(for: item) else { return }
                self.galleryWindow?.orderOut(nil)
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(120))
                    self?.syncOverlaySettings()
                    self?.overlayController.beginAnnotating(existingImage: cg)
                }
            }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SnapShot Gallery — MiniBox"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: view)
        MiniBoxWindowDragInstaller.install(on: window)

        self.galleryWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    public func makeSettingsView() -> AnyView? {
        AnyView(SnapShotSettingsView())
    }

    private func syncOverlaySettings() {
        overlayController.playSoundOnCopy = UserDefaults.standard.bool(forKey: SnapShotPreferences.playSoundKey)
    }

    private static func postSyntheticPaste() {
        // Use a private event source so physical trigger modifiers (⌃ / ⇧) don't pollute ⌘V.
        let source = CGEventSource(stateID: .privateState)
        let keyCode = CGKeyCode(kVK_ANSI_V)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
