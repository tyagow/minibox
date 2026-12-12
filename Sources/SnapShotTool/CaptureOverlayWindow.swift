import AppKit
import MiniBoxCore
import UniformTypeIdentifiers

@MainActor
public final class CaptureOverlayController: CaptureCanvasDelegate {
    private var panels: [OverlayPanel] = []
    private var canvases: [CaptureCanvasView] = []
    private var isActive: Bool = false

    public var onCaptureCompleted: (@MainActor (CGImage) -> Void)?
    public var playSoundOnCopy: Bool = true
    public var defaultSaveDirectory: URL {
        SnapShotStorage.shared.folderURL
    }

    public init() {}

    public func beginCapture(preselectFullScreen: Bool = false, showsCursor: Bool = false,
                             includeOwnAppWindows: Bool = false) {
        MiniBoxPrumoEngine.prewarmVision()
        guard !isActive else {
            dismissAll()
            return
        }
        isActive = true

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let displays = try await ScreenCaptureService.captureAllDisplays(
                    showsCursor: showsCursor, includeOwnAppWindows: includeOwnAppWindows
                )
                self.presentOverlays(for: displays, preselectFullScreen: preselectFullScreen)
            } catch ScreenCaptureError.permissionDenied {
                self.isActive = false
                Permissions.showScreenRecordingAlert()
            } catch {
                self.isActive = false
                ToastHUD.shared.show(
                    title: "Capture Failed",
                    subtitle: error.localizedDescription,
                    symbolName: "exclamationmark.triangle.fill",
                    accent: .orange,
                    duration: 2.5
                )
            }
        }
    }

    /// Re-opens an existing saved image in the Flameshot annotation canvas so you can add more markup.
    public func beginAnnotating(existingImage: CGImage) {
        if isActive {
            dismissAll()
        }
        guard let screen = NSScreen.main ?? NSScreen.screens.first,
              let displayID = screen.displayID else {
            return
        }

        isActive = true
        let screenFrame = screen.frame
        let scale = screen.backingScaleFactor
        let canvasW = Int((screenFrame.width * scale).rounded())
        let canvasH = Int((screenFrame.height * scale).rounded())

        // Composite the existing screenshot centered on a sleek dark backdrop of the display size
        let cs = existingImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: canvasW,
            height: canvasH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            isActive = false
            return
        }

        ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        let maxFitW = CGFloat(canvasW) * 0.84
        let maxFitH = CGFloat(canvasH) * 0.78
        let fitScale = min(1.0, min(maxFitW / CGFloat(existingImage.width), maxFitH / CGFloat(existingImage.height)))
        let drawW = (CGFloat(existingImage.width) * fitScale).rounded()
        let drawH = (CGFloat(existingImage.height) * fitScale).rounded()
        let drawX = ((CGFloat(canvasW) - drawW) / 2).rounded()
        let drawY = ((CGFloat(canvasH) - drawH) / 2).rounded()

        ctx.interpolationQuality = .high
        ctx.draw(existingImage, in: CGRect(x: drawX, y: drawY, width: drawW, height: drawH))
        guard let backdropImage = ctx.makeImage() else {
            isActive = false
            return
        }

        let display = CapturedDisplay(
            screen: screen,
            displayID: displayID,
            image: backdropImage,
            scaleFactor: scale
        )

        let logicalSel = CGRect(
            x: drawX / scale,
            y: (CGFloat(canvasH) - drawY - drawH) / scale,
            width: drawW / scale,
            height: drawH / scale
        )

        presentOverlays(for: [display], preselectFullScreen: false, initialSelection: logicalSel)
    }

    public func dismissAll() {
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
        }
        panels.removeAll()
        canvases.removeAll()
        isActive = false
        NSCursor.arrow.set()
    }

    private func presentOverlays(
        for displays: [CapturedDisplay],
        preselectFullScreen: Bool,
        initialSelection: CGRect? = nil
    ) {
        let mouseLocation = NSEvent.mouseLocation
        var targetPanel: OverlayPanel?

        for display in displays {
            let screenFrame = display.screen.frame
            let isMouseScreen = screenFrame.contains(mouseLocation)
            let panel = OverlayPanel(
                contentRect: screenFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .screenSaver
            panel.isOpaque = true
            panel.backgroundColor = .black
            panel.hasShadow = false
            panel.ignoresMouseEvents = false
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.setFrame(screenFrame, display: true)

            let canvas = CaptureCanvasView(
                frame: NSRect(origin: .zero, size: screenFrame.size),
                capturedDisplay: display,
                preselectFullScreen: preselectFullScreen && isMouseScreen
            )
            if let initialSelection {
                canvas.selectionRect = initialSelection
            }
            if initialSelection == nil {
                canvas.onPrumo = { [weak self] rule, anchor in
                    self?.dismissAll()
                    PrumoWatch.shared.show(rule, anchor: anchor, screen: display.screen)
                }
                canvas.onIncludeMiniBox = { [weak self] in
                    self?.dismissAll()
                    self?.beginCapture(includeOwnAppWindows: true)
                }
            }
            canvas.delegate = self
            panel.contentView = canvas

            panels.append(panel)
            canvases.append(canvas)

            panel.orderFrontRegardless()
            if isMouseScreen || targetPanel == nil {
                targetPanel = panel
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        if let targetPanel {
            targetPanel.makeKeyAndOrderFront(nil)
            if let content = targetPanel.contentView {
                targetPanel.makeFirstResponder(content)
            }
        }
        NSCursor.crosshair.set()
    }

    // MARK: - CaptureCanvasDelegate

    public func canvasDidActivateSelection(_ canvas: CaptureCanvasView) {
        for other in canvases where other !== canvas {
            other.clearSelectionFromOtherDisplay()
        }
        if let window = canvas.window {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(canvas)
        }
    }

    public func canvas(_ canvas: CaptureCanvasView, didRequestCopy image: CGImage, pixelSize: CGSize) {
        let copied = ScreenCaptureService.copyToClipboard(image)
        let saved = SnapShotStorage.shared.autoSaveIfEnabled(image)
        onCaptureCompleted?(image)
        dismissAll()

        if playSoundOnCopy {
            NSSound(named: NSSound.Name("Pop"))?.play()
        }

        if copied {
            let subtitle: String
            if saved != nil {
                subtitle = "\(Int(pixelSize.width)) × \(Int(pixelSize.height)) px • Saved to Gallery"
            } else {
                subtitle = "\(Int(pixelSize.width)) × \(Int(pixelSize.height)) px"
            }
            ToastHUD.shared.show(
                title: "Copied to Clipboard",
                subtitle: subtitle,
                symbolName: "doc.on.clipboard.fill",
                accent: .green
            )
        } else {
            ToastHUD.shared.show(
                title: "Clipboard Copy Failed",
                symbolName: "exclamationmark.triangle.fill",
                accent: .orange
            )
        }
    }

    public func canvas(_ canvas: CaptureCanvasView, didRequestSave image: CGImage) {
        onCaptureCompleted?(image)
        dismissAll()

        NSApp.activate(ignoringOtherApps: true)
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.png]
        savePanel.canCreateDirectories = true
        savePanel.directoryURL = defaultSaveDirectory
        savePanel.nameFieldStringValue = ScreenCaptureService.defaultFilename()
        savePanel.title = "Save Annotated Screenshot"

        if savePanel.runModal() == .OK, let url = savePanel.url {
            do {
                try ScreenCaptureService.savePNG(image, to: url)
                // If user saved outside the library folder, also keep a copy in the auto-save library
                let chosenDir = url.deletingLastPathComponent().standardizedFileURL
                let libraryDir = SnapShotStorage.shared.folderURL.standardizedFileURL
                if chosenDir == libraryDir {
                    SnapShotStorage.shared.reload()
                } else {
                    _ = SnapShotStorage.shared.autoSaveIfEnabled(image)
                }

                if UserDefaults.standard.bool(forKey: SnapShotPreferences.alsoCopyOnSaveKey) {
                    ScreenCaptureService.copyToClipboard(image)
                }
                ToastHUD.shared.show(
                    title: "Saved Screenshot",
                    subtitle: url.lastPathComponent,
                    symbolName: "checkmark.circle.fill",
                    accent: .green
                )
            } catch {
                ToastHUD.shared.show(
                    title: "Save Failed",
                    subtitle: error.localizedDescription,
                    symbolName: "exclamationmark.triangle.fill",
                    accent: .red,
                    duration: 2.5
                )
            }
        }
    }

    public func canvas(_ canvas: CaptureCanvasView, didRequestPin image: CGImage, screenRect: NSRect) {
        let saved = SnapShotStorage.shared.autoSaveIfEnabled(image)
        onCaptureCompleted?(image)
        dismissAll()
        PinnedImageManager.shared.pin(image: image, initialScreenRect: screenRect)
        ToastHUD.shared.show(
            title: saved == nil ? "Pinned" : "Pinned & Saved",
            subtitle: "Drag to move • Hover for actions",
            symbolName: "pin.fill",
            accent: .orange
        )
    }

    public func canvas(_ canvas: CaptureCanvasView, didRequestAskPrism image: CGImage, pixelSize: CGSize) {
        _ = SnapShotStorage.shared.autoSaveIfEnabled(image)
        onCaptureCompleted?(image)
        dismissAll()
        SnapShotHandoff.askPrism(image)
    }

    public func canvas(_ canvas: CaptureCanvasView, didSendToTicker image: CGImage) {
        _ = SnapShotStorage.shared.autoSaveIfEnabled(image)
        onCaptureCompleted?(image)
        dismissAll()
    }

    public func canvasDidCancel(_ canvas: CaptureCanvasView) {
        dismissAll()
    }
}

@MainActor
enum SnapShotHandoff {
    static func sendToTicker(confirmedText: String?) -> Bool {
        guard let text = confirmedText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return false }
        return MiniBoxHandoff.shared.broadcastToTicker(
            .text(text, sourceAppID: "snapshot", sourceName: "SnapShot")
        )
    }

    static func askPrism(_ image: CGImage) {
        guard let pngData = AnnotationRenderer.pngData(from: image) else {
            ToastHUD.shared.show(
                title: "Unable to Encode Screenshot",
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalAmber,
                duration: 2.5
            )
            return
        }

        let payload = ImageHandoffPayload(
            pngData: pngData,
            pixelWidth: image.width,
            pixelHeight: image.height,
            sourceName: "SnapShot"
        )
        let handled = MiniBoxHandoff.shared.sendImageForAnalysis(payload)
        if !handled {
            ToastHUD.shared.show(
                title: "Prism is not enabled",
                subtitle: "Enable Prism in MiniBox to analyze screenshots",
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalAmber,
                duration: 2.5
            )
        }
    }
}

// minibox-audit:ignore APPKIT-004 -- Full-screen capture overlay reserves dragging for region selection
private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
