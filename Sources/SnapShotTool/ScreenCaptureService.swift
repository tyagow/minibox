import AppKit
import CoreGraphics
import Foundation
import MiniBoxCore
@preconcurrency import ScreenCaptureKit

public struct CapturedDisplay {
    public let screen: NSScreen
    public let displayID: CGDirectDisplayID
    public let image: CGImage
    public let scaleFactor: CGFloat
    var windows: [(target: PrumoWindow, frame: CGRect)] = []
    var includesMiniBox = false
}

public enum ScreenCaptureError: Error, LocalizedError {
    case permissionDenied
    case noDisplaysFound
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is required to capture the screen."
        case .noDisplaysFound:
            return "No active displays found to capture."
        case .captureFailed(let message):
            return "Screen capture failed: \(message)"
        }
    }
}

@MainActor
public enum ScreenCaptureService {
    public static func captureAllDisplays(showsCursor: Bool = false, includeOwnAppWindows: Bool = false) async throws -> [CapturedDisplay] {
        // Query ScreenCaptureKit directly rather than gating on `CGPreflightScreenCaptureAccess()`,
        // which can remain stale after granting permission until app relaunch.
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            if !CGPreflightScreenCaptureAccess() {
                throw ScreenCaptureError.permissionDenied
            }
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }

        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            throw ScreenCaptureError.noDisplaysFound
        }

        let currentPID = ProcessInfo.processInfo.processIdentifier
        let ownWindows = includeOwnAppWindows ? [] : content.windows.filter { $0.owningApplication?.processID == currentPID }
        // Freeze the front-to-back order before SnapShot puts its panels over the desktop.
        let order = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let windows = order.compactMap { entry -> SCWindow? in
            guard let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  let window = content.windows.first(where: { $0.windowID == id }),
                  let app = window.owningApplication, window.windowLayer >= 0,
                  includeOwnAppWindows || app.processID != currentPID else { return nil }
            return window
        }

        var results: [CapturedDisplay] = []

        for screen in screens {
            guard let displayID = screen.displayID,
                  let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
                continue
            }

            let filter = SCContentFilter(display: scDisplay, excludingWindows: ownWindows)
            let config = SCStreamConfiguration()
            let scale = screen.backingScaleFactor
            config.width = Int((screen.frame.width * scale).rounded())
            config.height = Int((screen.frame.height * scale).rounded())
            config.showsCursor = showsCursor
            config.capturesAudio = false
            config.scalesToFit = false

            do {
                let image = try await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                )
                results.append(CapturedDisplay(
                    screen: screen,
                    displayID: displayID,
                    image: image,
                    scaleFactor: scale,
                    windows: windows.compactMap { window in
                        guard window.frame.intersects(scDisplay.frame), let app = window.owningApplication else { return nil }
                        let target = PrumoWindow(windowID: window.windowID, bundleID: app.bundleIdentifier,
                                                 title: window.title ?? "")
                        return (target, window.frame.offsetBy(dx: -scDisplay.frame.minX, dy: -scDisplay.frame.minY))
                    },
                    includesMiniBox: includeOwnAppWindows
                ))
            } catch {
                throw ScreenCaptureError.captureFailed(error.localizedDescription)
            }
        }

        guard !results.isEmpty else {
            throw ScreenCaptureError.noDisplaysFound
        }

        return results
    }

    /// An isolated, shadow-free window keeps the watch pill and overlapping windows out of the evidence.
    static func captureWindow(_ target: PrumoWindow, includeOwnAppWindows: Bool = false) async throws
        -> (image: CGImage, scale: CGFloat)? {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let candidates = content.windows.filter { window in
            guard let app = window.owningApplication, app.bundleIdentifier == target.bundleID,
                  includeOwnAppWindows || app.processID != ProcessInfo.processInfo.processIdentifier else { return false }
            return window.windowID == target.windowID || (!target.title.isEmpty && window.title == target.title)
        }
        guard let window = candidates.first(where: { $0.windowID == target.windowID })
                ?? (candidates.count == 1 ? candidates.first : nil) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.ignoreShadowsSingleWindow = true
        config.showsCursor = false
        config.width = Int((window.frame.width * scale).rounded())
        config.height = Int((window.frame.height * scale).rounded())
        config.scalesToFit = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard image.width == config.width, image.height == config.height else { return nil }
        return (image, scale)
    }

    @discardableResult
    public static func copyToClipboard(_ image: CGImage) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let nsImage = NSImage(
            cgImage: image,
            size: NSSize(width: image.width, height: image.height)
        )

        var wrote = false
        if let pngData = AnnotationRenderer.pngData(from: image) {
            pasteboard.declareTypes([.png, .tiff], owner: nil)
            wrote = pasteboard.setData(pngData, forType: .png)
            if let tiff = nsImage.tiffRepresentation {
                _ = pasteboard.setData(tiff, forType: .tiff)
            }
        } else {
            wrote = pasteboard.writeObjects([nsImage])
        }
        return wrote
    }

    public static func savePNG(_ image: CGImage, to url: URL) throws {
        guard let data = AnnotationRenderer.pngData(from: image) else {
            throw ScreenCaptureError.captureFailed("Could not encode PNG data.")
        }
        try data.write(to: url, options: .atomic)
    }

    public static func defaultFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "SnapShot_\(formatter.string(from: Date())).png"
    }
}

public extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
