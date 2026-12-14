import AppKit
import MiniBoxCore

/// What the user can do with a saved capture. The page, the menu and the search use the same actions.
@MainActor
public enum SnapShotActions {
    public static func copy(_ item: SavedScreenshot, from storage: SnapShotStorage = .shared) {
        guard let image = load(item, storage) else { return }
        ScreenCaptureService.copyToClipboard(image)
        ToastHUD.shared.show(title: "Captura copiada", subtitle: item.filename, symbolName: "doc.on.clipboard.fill",
                             accent: MiniBoxTheme.signalGreen)
    }

    static func askChat(_ item: SavedScreenshot, _ storage: SnapShotStorage) {
        guard let image = load(item, storage), let png = AnnotationRenderer.pngData(from: image) else { return }
        let payload = ImageHandoffPayload(pngData: png, pixelWidth: image.width, pixelHeight: image.height, sourceName: "SnapShot")
        if !MiniBoxHandoff.shared.sendImageForAnalysis(payload) { warn("O Chat está desligado", "Ligue em Ajustes") }
    }

    /// Opens a saved capture in the Veto Image Studio.
    static func openInStudio(_ item: SavedScreenshot, _ storage: SnapShotStorage) {
        guard let image = load(item, storage) else { return }
        openInStudio(image, source: "SnapShot · \(item.momentLabel)")
    }

    /// Sends a picture to the Image Studio through `MiniBoxImageStudioBus`. False when it could not leave.
    @discardableResult
    public static func openInStudio(_ image: CGImage, source: String, prompt: String? = nil) -> Bool {
        guard let png = AnnotationRenderer.pngData(from: image) else {
            warn("Não consegui preparar a imagem", source)
            return false
        }
        let handoff = MiniBoxImageStudioHandoff(imagePNGData: png, sourceLabel: source, initialPrompt: prompt)
        guard MiniBoxImageStudioBus.open(handoff) else {
            warn("O Chat está desligado", "Ligue em Ajustes")
            return false
        }
        return true
    }

    /// The id of the action that pins an image entity on screen. The Image Studio uses it.
    public static let pinEntityActionID = "snapshot.pin"

    /// Lets other mini-apps pin a picture on screen. The host calls this once at launch.
    public static func registerEntityActions() {
        MiniBoxHandoff.shared.registerEntityAction(MiniBoxEntityAction(
            id: pinEntityActionID,
            targetAppID: "snapshot",
            title: "Fixar na tela",
            symbolName: "pin",
            acceptedKinds: [.image]
        ) { entity in
            guard let png = entity.pngData, let provider = CGDataProvider(data: png as CFData),
                  let image = CGImage(pngDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            else { return }
            pin(image)
        })
    }

    static func sendToRadar(_ item: SavedScreenshot) {
        let message = MiniBoxEntity.text(item.filename, title: "Captura guardada: \(item.dimensionsLabel)", details: item.url.path,
                                         sourceAppID: "snapshot", sourceName: "SnapShot")
        if MiniBoxHandoff.shared.broadcastToTicker(message) {
            ToastHUD.shared.show(title: "No Radar", subtitle: item.filename, symbolName: "dot.radiowaves.left.and.right",
                                 accent: MiniBoxTheme.signalGreen)
        } else { warn("O Radar está desligado", "Ligue em Ajustes") }
    }

    static func pin(_ item: SavedScreenshot, _ storage: SnapShotStorage) {
        guard let image = load(item, storage) else { return }
        pin(image)
    }

    static func pin(_ image: CGImage) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let scale = screen?.backingScaleFactor ?? 2
        let size = NSSize(width: min(CGFloat(image.width) / scale, 800), height: min(CGFloat(image.height) / scale, 600))
        let visible = screen?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1200, height: 800)
        PinnedImageManager.shared.pin(image: image, initialScreenRect: NSRect(
            x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height))
    }

    private static func load(_ item: SavedScreenshot, _ storage: SnapShotStorage) -> CGImage? {
        let image = storage.loadCGImage(for: item)
        if image == nil { warn("Não consegui abrir a captura", item.filename) }
        return image
    }

    private static func warn(_ title: String, _ detail: String) {
        ToastHUD.shared.show(title: title, subtitle: detail, symbolName: "exclamationmark.triangle.fill",
                             accent: MiniBoxTheme.signalAmber, duration: 2.5)
    }
}
