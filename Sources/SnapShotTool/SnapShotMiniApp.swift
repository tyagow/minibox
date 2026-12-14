import AppKit
import Carbon.HIToolbox
import MiniBoxCore
import SwiftUI

@MainActor
public final class SnapShotMiniApp: MiniApp {
    public static let pasteLastActionID = "snapshot.paste-last"
    public static let galleryActionID = "snapshot.gallery"
    public static let replayPauseActionID = "snapshot.replay-pause"

    public let id = "snapshot"
    public let name = "SnapShot"
    public let tagline = "Marque uma área da tela, desenhe em cima e use a captura em qualquer app."
    public let symbolName = "viewfinder.rectangular"
    public let accentColor = Color(red: 1.0, green: 0.34, blue: 0.25)
    public let category: MiniAppCategory = .capture
    public let defaultHotkey: HotkeyDescriptor? = .cmdShiftX

    private let overlayController = CaptureOverlayController()
    /// The app shows the page with the captures.
    public var onOpenGallery: (@MainActor () -> Void)?
    private var lastCapturedImage: CGImage?
    private var hasPromptedAccessibilityThisSession = false

    public init() {
        SnapShotPreferences.registerDefaults()
        _ = SnapShotStorage.shared
        ReplayCoordinator.shared.bootstrap()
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
                title: "Colar a última captura",
                symbolName: "doc.on.clipboard.fill",
                defaultHotkey: .ctrlShiftV
            ) { [weak self] in
                self?.pasteLastScreenshot()
            },
            MiniAppShortcutAction(
                id: Self.galleryActionID,
                title: "Abrir as capturas",
                symbolName: "photo.stack.fill",
                defaultHotkey: .ctrlShiftG
            ) { [weak self] in
                self?.openGallery()
            },
            MiniAppShortcutAction(
                id: Self.replayPauseActionID,
                title: "Pausar ou retomar a gravação do Replay",
                symbolName: "pause.circle",
                defaultHotkey: nil
            ) {
                ReplayCoordinator.shared.toggleRecordingPause()
            }
        ]
    }

    public var menuActions: [MiniAppMenuAction] {
        var actions = [
            MiniAppMenuAction(
                id: "snapshot.region",
                title: "Capturar a tela",
                symbolName: "crop"
            ) { [weak self] in
                self?.captureRegion()
            },
            MiniAppMenuAction(
                id: Self.pasteLastActionID,
                title: "Colar a última captura",
                symbolName: "doc.on.clipboard.fill"
            ) { [weak self] in
                self?.pasteLastScreenshot()
            },
            MiniAppMenuAction(
                id: Self.galleryActionID,
                title: "Abrir as capturas",
                symbolName: "photo.stack"
            ) { [weak self] in
                self?.openGallery()
            },
            MiniAppMenuAction(
                id: "snapshot.fullscreen",
                title: "Capturar a tela inteira",
                symbolName: "rectangle.dashed"
            ) { [weak self] in
                self?.captureFullScreen()
            },
            MiniAppMenuAction(
                id: "snapshot.openFolder",
                title: "Abrir a pasta das capturas",
                symbolName: "folder.fill"
            ) {
                SnapShotStorage.shared.openFolderInFinder()
            }
        ]
        let replay = ReplayCoordinator.shared
        if replay.settings.enabled {
            actions.append(MiniAppMenuAction(
                id: Self.replayPauseActionID,
                title: replay.userPaused ? "Retomar a gravação do Replay" : "Pausar a gravação do Replay",
                symbolName: replay.userPaused ? "record.circle" : "pause.circle"
            ) { replay.toggleRecordingPause() })
        }
        return actions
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
                title: "Nenhuma captura ainda",
                subtitle: "Faça uma com ⌘⇧X",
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
                    title: "Última captura colada",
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
                title: "Captura copiada. Aperte ⌘V",
                subtitle: "Com a permissão de Acessibilidade, o MiniBox cola sozinho",
                symbolName: "doc.on.clipboard.fill",
                accent: .blue,
                duration: 2.6
            )
        }
    }

    public func captureActiveWindow() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let candidates = (try? await CaptureWindowResolver.fetchShareableWindows(excludingPID: ownPID)) ?? []
            guard let top = candidates.first,
                  let image = try? await CaptureWindowResolver.captureWindow(windowID: top.windowID, ignoreShadows: true) else {
                self.captureRegion()
                return
            }
            self.syncOverlaySettings()
            self.overlayController.beginAnnotating(existingImage: image)
        }
    }

    public func openReplayFrameForCrop(_ image: CGImage) {
        syncOverlaySettings()
        overlayController.beginAnnotating(existingImage: image)
    }

    public func openReplayFrameInStudio(_ image: CGImage, sourceLabel: String) {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        MiniBoxImageStudioBus.open(MiniBoxImageStudioHandoff(imagePNGData: png, sourceLabel: sourceLabel))
    }

    public func annotateExisting(_ item: SavedScreenshot) {
        guard let cg = SnapShotStorage.shared.loadCGImage(for: item) else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            self?.syncOverlaySettings()
            self?.overlayController.beginAnnotating(existingImage: cg)
        }
    }

    public func openGallery() { onOpenGallery?() }

    public let supportsStandaloneWindow = false

    public func makeMainView() -> AnyView? {
        AnyView(SnapShotPage(
            storage: .shared,
            shortcut: MiniAppRegistry.persistedHotkeyDisplayString(forActionID: id, defaultHotkey: defaultHotkey) ?? "",
            onCapture: { [weak self] in self?.captureRegion() },
            onCaptureWindow: { [weak self] in self?.captureActiveWindow() },
            onCaptureScreen: { [weak self] in self?.captureFullScreen() },
            onAnnotate: { [weak self] in self?.annotateExisting($0) },
            onCropReplayFrame: { [weak self] image in self?.openReplayFrameForCrop(image) },
            onOpenReplayInStudio: { [weak self] image, label in self?.openReplayFrameInStudio(image, sourceLabel: label) }
        ))
    }

    /// Replay as its own place of the main window: the live stage of the last minutes of the screen.
    public func makeReplayView() -> AnyView {
        AnyView(ReplayLiveStageView(
            onCropFrame: { [weak self] image in self?.openReplayFrameForCrop(image) },
            onOpenInStudio: { [weak self] image, label in self?.openReplayFrameInStudio(image, sourceLabel: label) }
        )
        .background(.miniboxPageCanvas)
        .environment(\.colorScheme, .dark))
    }

    /// The newest saved capture, ready for the Image Studio. Nil when there is none.
    public func latestStudioHandoff() -> MiniBoxImageStudioHandoff? {
        guard let item = SnapShotStorage.shared.items.first, let data = try? Data(contentsOf: item.url) else { return nil }
        let png: Data? = data.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? data
            : NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
        return png.map { MiniBoxImageStudioHandoff(imagePNGData: $0, sourceLabel: "SnapShot · \(item.momentLabel)") }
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
