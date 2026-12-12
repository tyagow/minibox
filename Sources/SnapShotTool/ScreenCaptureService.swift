import AppKit
import CoreGraphics
import Foundation
import MiniBoxCore
@preconcurrency import ScreenCaptureKit

/// Made once and never changed. `NSScreen` is used only on the main actor.
public struct CapturedDisplay: @unchecked Sendable {
    public let screen: NSScreen
    public let displayID: CGDirectDisplayID
    public let image: CGImage
    public let scaleFactor: CGFloat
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
    public static func captureAllDisplays(showsCursor: Bool = false) async throws -> [CapturedDisplay] {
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
        let ownWindows = content.windows.filter { $0.owningApplication?.processID == currentPID }

        // All monitors at the same moment, so a moving window is not in two pictures.
        let shots = screens.compactMap { screen -> Task<CapturedDisplay, any Error>? in
            guard let displayID = screen.displayID,
                  let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else { return nil }
            let scale = screen.backingScaleFactor
            let filter = SCContentFilter(display: scDisplay, excludingWindows: ownWindows)
            let config = SCStreamConfiguration()
            config.width = Int((screen.frame.width * scale).rounded())
            config.height = Int((screen.frame.height * scale).rounded())
            config.showsCursor = showsCursor
            config.capturesAudio = false
            config.scalesToFit = false
            return Task { @MainActor in
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                return CapturedDisplay(screen: screen, displayID: displayID, image: image, scaleFactor: scale)
            }
        }
        // A monitor that fails or sleeps must not cancel the others.
        var results: [CapturedDisplay] = []
        var failure: (any Error)?
        for shot in shots {
            do { results.append(try await shot.value) } catch { failure = error }
        }
        if results.isEmpty, let failure { throw ScreenCaptureError.captureFailed(failure.localizedDescription) }

        guard !results.isEmpty else {
            throw ScreenCaptureError.noDisplaysFound
        }

        return results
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
