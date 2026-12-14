import AppKit
import MiniBoxCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public final class CaptureOverlayController: CaptureCanvasDelegate {
    private var panels: [OverlayPanel] = []
    private var canvases: [CaptureCanvasView] = []
    private var stitchedSegments: [CaptureStripSegment] = []
    private var sourceAppNameAtCapture: String?
    private var isActive: Bool = false
    private var sessionGeneration = 0
    private var windowLookup: Task<Void, Never>?
    private var windowCapture: Task<Void, Never>?

    public var onCaptureCompleted: (@MainActor (CGImage) -> Void)?
    public var playSoundOnCopy: Bool = true
    public var defaultSaveDirectory: URL {
        SnapShotStorage.shared.folderURL
    }

    public init() {}

    public func beginCapture(preselectFullScreen: Bool = false, showsCursor: Bool = false) {
        guard !isActive else {
            dismissAll()
            return
        }
        isActive = true
        stitchedSegments.removeAll()
        let frontApp = NSWorkspace.shared.frontmostApplication
        if frontApp?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            sourceAppNameAtCapture = frontApp?.localizedName
        } else {
            sourceAppNameAtCapture = nil
        }

        Task { @MainActor [weak self, generation = sessionGeneration] in
            guard let self else { return }
            do {
                let displays = try await ScreenCaptureService.captureAllDisplays(showsCursor: showsCursor)
                guard self.sessionGeneration == generation else { return }
                self.presentOverlays(for: displays, preselectFullScreen: preselectFullScreen)
            } catch ScreenCaptureError.permissionDenied {
                guard self.sessionGeneration == generation else { return }
                self.isActive = false
                Permissions.showScreenRecordingAlert()
            } catch {
                guard self.sessionGeneration == generation else { return }
                self.isActive = false
                ToastHUD.shared.show(
                    title: "A captura falhou",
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
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first else { return }
        annotate(existingImage, on: screen)
    }

    private func annotate(_ existingImage: CGImage, on screen: NSScreen) {
        guard let displayID = screen.displayID else { return }
        if isActive { dismissAll() }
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
        sessionGeneration += 1
        windowLookup?.cancel()
        windowLookup = nil
        windowCapture?.cancel()
        windowCapture = nil
        for canvas in canvases { canvas.teardown() }
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
        }
        panels.removeAll()
        canvases.removeAll()
        stitchedSegments.removeAll()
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
            // minibox-audit:ignore APPKIT-004 -- Full-screen capture overlay locks position so dragging draws annotations
            panel.isMovable = false
            panel.isMovableByWindowBackground = false
            panel.ignoresMouseEvents = false
            panel.acceptsMouseMovedEvents = true
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.setFrame(screenFrame, display: true)

            let canvas = CaptureCanvasView(
                frame: NSRect(origin: .zero, size: screenFrame.size),
                capturedDisplay: display,
                preselectFullScreen: preselectFullScreen && isMouseScreen
            )
            canvas.sourceAppName = sourceAppNameAtCapture
            if let initialSelection {
                canvas.selectionRect = initialSelection
            }
            canvas.delegate = self
            panel.contentView = canvas
            if isMouseScreen {
                canvas.hasPointer = true
                canvas.currentMousePoint = canvas.convert(panel.convertPoint(fromScreen: mouseLocation), from: nil)
            }

            panels.append(panel)
            canvases.append(canvas)

            panel.orderFrontRegardless()
            if isMouseScreen || targetPanel == nil {
                targetPanel = panel
            }
        }

        if initialSelection == nil { applyMode(SnapShotCaptureMode.loadSaved()) }

        // The panel takes the keyboard without making MiniBox the active app. An active MiniBox sends the user to the
        // desktop of its other windows, and the app below loses its place in front.
        if let targetPanel {
            targetPanel.makeKeyAndOrderFront(nil)
            targetPanel.makeFirstResponder(targetPanel.contentView)
        }
        NSCursor.crosshair.set()
    }

    // MARK: - CaptureCanvasDelegate

    public func canvas(_ canvas: CaptureCanvasView, didChoose mode: SnapShotCaptureMode) {
        mode.save()
        applyMode(mode)
        canvas.window?.makeFirstResponder(canvas)
    }

    private func applyMode(_ mode: SnapShotCaptureMode) {
        windowCapture?.cancel()
        windowLookup?.cancel()
        for canvas in canvases { canvas.setCaptureMode(mode) }
        guard mode == .window else { return }
        windowLookup = Task { [weak self] in
            do {
                let windows = try await CaptureWindowResolver.fetchShareableWindows(excludingPID: ProcessInfo.processInfo.processIdentifier)
                guard !Task.isCancelled, let self else { return }
                for canvas in self.canvases { canvas.windowCandidates = windows }
            } catch {
                guard !Task.isCancelled else { return }
                ToastHUD.shared.show(title: "Não consegui listar as janelas", subtitle: error.localizedDescription,
                                     symbolName: "macwindow", accent: .orange)
            }
        }
    }

    public func canvas(_ canvas: CaptureCanvasView, didClickWindowAt point: CGPoint) {
        windowCapture?.cancel()
        windowCapture = Task { [weak self, weak canvas, windowLookup] in
            await windowLookup?.value
            guard !Task.isCancelled, let canvas, let candidate = canvas.windowCandidate(at: point) else { return }
            do {
                let image = try await CaptureWindowResolver.captureWindow(windowID: candidate.windowID)
                guard !Task.isCancelled, let self else { return }
                self.sourceAppNameAtCapture = candidate.appName
                self.annotate(image, on: canvas.capturedDisplay.screen)
            } catch {
                guard !Task.isCancelled, let self else { return }
                ToastHUD.shared.show(title: "Não consegui capturar a janela", subtitle: error.localizedDescription,
                                     symbolName: "macwindow", accent: .orange)
                self.applyMode(.window)
            }
        }
    }

    /// The keyboard follows the pointer to another monitor until one of them has a selection.
    public func canvasDidReceivePointer(_ canvas: CaptureCanvasView) {
        guard let window = canvas.window, !window.isKeyWindow, !canvases.contains(where: { $0.selectionRect != nil }) else { return }
        window.makeKey()
        window.makeFirstResponder(canvas)
        NSCursor.crosshair.set()
    }

    @discardableResult
    public func canvasDidActivateSelection(_ canvas: CaptureCanvasView, stitchPreserveOthers: Bool) -> Bool {
        windowCapture?.cancel()
        if stitchPreserveOthers {
            for other in canvases where other !== canvas {
                if let seg = other.captureCurrentStitchSegment() {
                    guard stage(seg) else { return false }
                }
                other.clearSelectionFromOtherDisplay()
            }
        } else {
            for other in canvases where other !== canvas {
                other.clearSelectionFromOtherDisplay()
            }
        }
        if let window = canvas.window {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(canvas)
        }
        return true
    }

    static func canStage(_ count: Int) -> Bool { count < 3 }

    private func stage(_ segment: CaptureStripSegment) -> Bool {
        guard Self.canStage(stitchedSegments.count) else {
            ToastHUD.shared.show(title: "Já há 3 recortes guardados",
                                 subtitle: "A quarta vaga é da seleção atual. Pressione Enter para copiar a costura.",
                                 symbolName: "rectangle.stack", accent: MiniBoxTheme.signalAmber, duration: 3)
            return false
        }
        stitchedSegments.append(segment)
        syncStitchedCount()
        return true
    }

    public func canvas(_ canvas: CaptureCanvasView, didStageStitchSegment segment: CaptureStripSegment) -> Bool {
        guard stage(segment) else { return false }
        ToastHUD.shared.show(
            title: "Costura · \(stitchedSegments.count) recorte\(stitchedSegments.count == 1 ? "" : "s") guardado\(stitchedSegments.count == 1 ? "" : "s")",
            subtitle: "Selecione outra região (em qualquer monitor) e aperte Enter",
            symbolName: "rectangle.stack.badge.plus",
            accent: Color(red: 0.42, green: 0.86, blue: 1.0),
            duration: 2.2
        )
        return true
    }

    public func canvasDidClearStitch(_ canvas: CaptureCanvasView) {
        stitchedSegments.removeAll()
        syncStitchedCount()
        ToastHUD.shared.show(
            title: "Costura limpa",
            symbolName: "xmark.rectangle",
            accent: MiniBoxTheme.signalAmber,
            duration: 1.6
        )
    }

    public func canvas(_ canvas: CaptureCanvasView, didRequestStartWatch spec: WatchedRegionSpec, baseline: CGImage) {
        dismissAll()
        RegionWatcherService.shared.startWatching(spec: spec, baselineImage: baseline)
        ToastHUD.shared.show(
            title: "Vigia ativo",
            subtitle: "Observando \(spec.label) · alerta no Radar se mudar",
            symbolName: "eye.trianglebadge.exclamationmark",
            accent: MiniBoxTheme.signalGreen,
            duration: 2.8
        )
    }

    private func syncStitchedCount() {
        let count = stitchedSegments.count
        for canvas in canvases {
            canvas.updateStitchedCount(count)
        }
    }

    private func finalizeImage(from canvas: CaptureCanvasView, currentImage: CGImage) -> CGImage {
        if let screenRect = canvas.currentSelectionScreenRect() {
            SnapshotReferenceStore.shared.record(
                image: currentImage,
                sourceRect: screenRect,
                displayID: canvas.capturedDisplay.displayID
            )
        }
        guard !stitchedSegments.isEmpty else { return currentImage }
        var segments = stitchedSegments
        let currentSegment = CaptureStripSegment(
            image: currentImage,
            sourceAppName: canvas.sourceAppName,
            displayName: canvas.capturedDisplay.screen.localizedName,
            capturedSizePt: canvas.selectionRect?.standardized.size ?? CGSize(width: currentImage.width, height: currentImage.height)
        )
        segments.append(currentSegment)
        return CaptureStripCompositor.compose(segments)?.image ?? currentImage
    }

    public func canvas(_ canvas: CaptureCanvasView, didRequestCopy image: CGImage, pixelSize: CGSize) {
        let stitchedCount = stitchedSegments.count
        let finalImage = finalizeImage(from: canvas, currentImage: image)
        let finalSize = CGSize(width: finalImage.width, height: finalImage.height)
        let copied = ScreenCaptureService.copyToClipboard(finalImage)
        let saved = SnapShotStorage.shared.autoSaveIfEnabled(finalImage)
        onCaptureCompleted?(finalImage)
        dismissAll()

        if playSoundOnCopy {
            NSSound(named: NSSound.Name("Pop"))?.play()
        }

        if copied {
            let stitchTag = stitchedCount > 0 ? " · \(stitchedCount + 1) recortes costurados" : ""
            let subtitle: String
            if saved != nil {
                subtitle = "\(Int(finalSize.width)) × \(Int(finalSize.height)) px\(stitchTag) · guardada"
            } else {
                subtitle = "\(Int(finalSize.width)) × \(Int(finalSize.height)) px\(stitchTag)"
            }
            ToastHUD.shared.show(
                title: stitchedCount > 0 ? "Costura copiada" : "Captura copiada",
                subtitle: subtitle,
                symbolName: stitchedCount > 0 ? "rectangle.stack.fill" : "doc.on.clipboard.fill",
                accent: .green
            )
        } else {
            ToastHUD.shared.show(
                title: "Não consegui copiar",
                symbolName: "exclamationmark.triangle.fill",
                accent: .orange
            )
        }
    }

    public func canvas(_ canvas: CaptureCanvasView, didRequestSave image: CGImage) {
        let finalImage = finalizeImage(from: canvas, currentImage: image)
        onCaptureCompleted?(finalImage)
        dismissAll()

        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.png]
        savePanel.canCreateDirectories = true
        savePanel.directoryURL = defaultSaveDirectory
        savePanel.nameFieldStringValue = ScreenCaptureService.defaultFilename()
        savePanel.title = "Salvar a captura"

        savePanel.showHere()
        if savePanel.runModal() == .OK, let url = savePanel.url {
            do {
                try ScreenCaptureService.savePNG(finalImage, to: url)
                // If user saved outside the library folder, also keep a copy in the auto-save library
                let chosenDir = url.deletingLastPathComponent().standardizedFileURL
                let libraryDir = SnapShotStorage.shared.folderURL.standardizedFileURL
                if chosenDir == libraryDir {
                    SnapShotStorage.shared.reload()
                } else {
                    _ = SnapShotStorage.shared.autoSaveIfEnabled(finalImage)
                }

                if UserDefaults.standard.bool(forKey: SnapShotPreferences.alsoCopyOnSaveKey) {
                    ScreenCaptureService.copyToClipboard(finalImage)
                }
                ToastHUD.shared.show(
                    title: "Captura salva",
                    subtitle: url.lastPathComponent,
                    symbolName: "checkmark.circle.fill",
                    accent: .green
                )
            } catch {
                ToastHUD.shared.show(
                    title: "Não consegui salvar",
                    subtitle: error.localizedDescription,
                    symbolName: "exclamationmark.triangle.fill",
                    accent: .red,
                    duration: 2.5
                )
            }
        }
    }

    public func canvas(_ canvas: CaptureCanvasView, didRequestPin image: CGImage, screenRect: NSRect) {
        let finalImage = finalizeImage(from: canvas, currentImage: image)
        let saved = SnapShotStorage.shared.autoSaveIfEnabled(finalImage)
        onCaptureCompleted?(finalImage)
        dismissAll()
        PinnedImageManager.shared.pin(image: finalImage, initialScreenRect: screenRect)
        ToastHUD.shared.show(
            title: saved == nil ? "Fixada na tela" : "Fixada na tela e guardada",
            subtitle: "Arraste para mover · use D no próximo print para Fantasma",
            symbolName: "pin.fill",
            accent: .orange
        )
    }

    public func canvas(
        _ canvas: CaptureCanvasView,
        didRequestAskPrism image: CGImage,
        pixelSize: CGSize,
        initialInstruction: String?
    ) {
        let finalImage = finalizeImage(from: canvas, currentImage: image)
        _ = SnapShotStorage.shared.autoSaveIfEnabled(finalImage)
        onCaptureCompleted?(finalImage)
        dismissAll()
        SnapShotHandoff.askPrism(finalImage, initialInstruction: initialInstruction)
    }

    public func canvas(_ canvas: CaptureCanvasView, didSendToTicker image: CGImage) {
        let finalImage = finalizeImage(from: canvas, currentImage: image)
        _ = SnapShotStorage.shared.autoSaveIfEnabled(finalImage)
        onCaptureCompleted?(finalImage)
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

    static func askPrism(_ image: CGImage, initialInstruction: String? = nil) {
        guard let pngData = AnnotationRenderer.pngData(from: image) else {
            ToastHUD.shared.show(
                title: "Não consegui preparar a captura",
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
            sourceName: "SnapShot",
            initialInstruction: initialInstruction
        )
        let handled = MiniBoxHandoff.shared.sendImageForAnalysis(payload)
        if !handled {
            ToastHUD.shared.show(
                title: "O Chat está desligado",
                subtitle: "Ligue nos ajustes do Veto",
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalAmber,
                duration: 2.5
            )
        }
    }
}

// minibox-audit:ignore APPKIT-004 -- Full-screen capture overlay reserves dragging for region selection
final class OverlayPanel: NSPanel {
    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        // minibox-audit:ignore APPKIT-004 -- Full-screen capture overlay locks position so dragging draws annotations
        isMovable = false
        isMovableByWindowBackground = false
    }

    override func cancelOperation(_ sender: Any?) {
        (contentView as? CaptureCanvasView)?.handleEscape()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 {
            if !event.isARepeat { cancelOperation(nil) }
            return
        }
        super.sendEvent(event)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
