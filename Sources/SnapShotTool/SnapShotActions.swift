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
        let screen = NSScreen.main ?? NSScreen.screens.first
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
