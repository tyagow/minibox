import AppKit
import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit

/// Immutable descriptor for a capturable desktop window in both Quartz (top-left)
/// and AppKit (bottom-left) global desktop coordinate spaces.
public struct CaptureWindowCandidate: Identifiable, Equatable, Hashable, Sendable {
    public var id: CGWindowID { windowID }

    public let windowID: CGWindowID
    public let pid: pid_t
    public let appName: String
    public let title: String
    /// Global Quartz coordinates (origin at top-left of primary display, +Y downward).
    public let quartzBounds: CGRect
    /// Global AppKit coordinates (origin at bottom-left of primary display, +Y upward).
    public let appKitBounds: CGRect
    /// Window opacity in `0.0...1.0`. Windows with alpha <= 0.01 are skipped.
    public let alpha: Double
    /// CGWindow level (normal app windows live at 0; Dock/MenuBar/overlays live >= 20).
    public let layer: Int
    /// Whether the window is currently mapped on screen.
    public let isOnScreen: Bool

    public init(
        windowID: CGWindowID,
        pid: pid_t,
        appName: String,
        title: String,
        quartzBounds: CGRect,
        appKitBounds: CGRect,
        alpha: Double = 1.0,
        layer: Int = 0,
        isOnScreen: Bool = true
    ) {
        self.windowID = windowID
        self.pid = pid
        self.appName = appName
        self.title = title
        self.quartzBounds = quartzBounds
        self.appKitBounds = appKitBounds
        self.alpha = alpha
        self.layer = layer
        self.isOnScreen = isOnScreen
    }

    /// Clean label suitable for overlay hover pills (`App — Window` or just `App`).
    public var displayLabel: String {
        let trimmedApp = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedTitle.isEmpty || trimmedTitle == trimmedApp {
            return trimmedApp.isEmpty ? "Janela" : trimmedApp
        }
        if trimmedApp.isEmpty {
            return trimmedTitle
        }
        return "\(trimmedApp) — \(trimmedTitle)"
    }
}

public enum CaptureWindowResolverError: Error, LocalizedError, Equatable, Sendable {
    case permissionDenied
    case windowNotFound(CGWindowID)
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Falta a permissão de Gravação de Tela para capturar janelas."
        case .windowNotFound(let id):
            return "A janela \(id) não está mais disponível para captura."
        case .captureFailed(let message):
            return "Não foi possível capturar a janela: \(message)"
        }
    }
}

/// Deterministic multi-monitor window hit-testing + desktop-independent `ScreenCaptureKit` capture.
/// Captures even partially occluded windows at full native Retina resolution without
/// bleeding pixels from overlapping windows sitting above them.
public enum CaptureWindowResolver {
    public static let defaultMinimumDimension: CGFloat = 40
    public static let defaultAllowedLayers: ClosedRange<Int> = 0...19

    // MARK: - Coordinate Space Conversion (Multi-Monitor Safe)

    /// Converts a Quartz top-left rect into AppKit bottom-left coordinates using the
    /// primary display height. Preserves negative X/Y origins on multi-monitor setups
    /// (e.g., left-placed LG Ultrawide or tall vertical BenQ).
    public static func quartzRectToAppKit(_ quartzRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        let normalized = quartzRect.standardized
        return CGRect(
            x: normalized.origin.x,
            y: primaryScreenHeight - normalized.maxY,
            width: normalized.size.width,
            height: normalized.size.height
        )
    }

    /// Converts an AppKit global screen point (e.g., `NSEvent.mouseLocation`) into Quartz
    /// global top-left coordinates.
    public static func appKitPointToQuartz(_ appKitPoint: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: appKitPoint.x, y: primaryScreenHeight - appKitPoint.y)
    }

    // MARK: - Pure Deterministic Hit-Testing

    /// Resolves the topmost capturable window at `quartzPoint`, preserving the front-to-back
    /// z-order of `candidates`. Skips `excludingPID`, invisible/zero-alpha windows, off-screen
    /// entries, out-of-layer system chrome, and tiny helper windows (< 40×40 by default).
    public static func resolveTopmostWindow(
        at quartzPoint: CGPoint,
        candidates: [CaptureWindowCandidate],
        excludingPID: pid_t,
        minimumDimension: CGFloat = defaultMinimumDimension,
        allowedLayers: ClosedRange<Int> = defaultAllowedLayers
    ) -> CaptureWindowCandidate? {
        for candidate in candidates {
            guard isEligible(
                candidate,
                excludingPID: excludingPID,
                minimumDimension: minimumDimension,
                allowedLayers: allowedLayers
            ) else {
                continue
            }
            if candidate.quartzBounds.standardized.contains(quartzPoint) {
                return candidate
            }
        }
        return nil
    }

    /// Filters a raw list of candidates into only capturable windows, preserving front-to-back z-order.
    public static func filterEligibleCandidates(
        _ candidates: [CaptureWindowCandidate],
        excludingPID: pid_t,
        minimumDimension: CGFloat = defaultMinimumDimension,
        allowedLayers: ClosedRange<Int> = defaultAllowedLayers
    ) -> [CaptureWindowCandidate] {
        candidates.filter {
            isEligible(
                $0,
                excludingPID: excludingPID,
                minimumDimension: minimumDimension,
                allowedLayers: allowedLayers
            )
        }
    }

    /// Pure deterministic converter that builds front-to-back `CaptureWindowCandidate` entries
    /// from a `CGWindowListCopyWindowInfo` snapshot, optionally intersected with shareable
    /// `SCWindow` IDs and enriched with fallback app/title metadata.
    public static func buildCandidates(
        from cgWindows: [[String: Any]],
        shareableMetadataByID: [CGWindowID: (appName: String, title: String)]? = nil,
        primaryScreenHeight: CGFloat,
        excludingPID: pid_t,
        minimumDimension: CGFloat = defaultMinimumDimension,
        allowedLayers: ClosedRange<Int> = defaultAllowedLayers
    ) -> [CaptureWindowCandidate] {
        var result: [CaptureWindowCandidate] = []
        result.reserveCapacity(cgWindows.count)

        for entry in cgWindows {
            guard let idNum = entry[kCGWindowNumber as String] as? NSNumber,
                  let pidNum = entry[kCGWindowOwnerPID as String] as? NSNumber else {
                continue
            }

            let windowID = CGWindowID(idNum.uint32Value)
            let pid = pid_t(pidNum.int32Value)
            guard pid != excludingPID else { continue }

            if let shareableMetadataByID, shareableMetadataByID[windowID] == nil {
                continue
            }

            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let isOnScreen = (entry[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? true

            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let quartzBounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }

            let cgApp = (entry[kCGWindowOwnerName as String] as? String) ?? ""
            let cgTitle = (entry[kCGWindowName as String] as? String) ?? ""
            let scMeta = shareableMetadataByID?[windowID]

            let resolvedApp = !cgApp.isEmpty ? cgApp : (scMeta?.appName ?? "")
            let resolvedTitle = !cgTitle.isEmpty ? cgTitle : (scMeta?.title ?? "")

            let candidate = CaptureWindowCandidate(
                windowID: windowID,
                pid: pid,
                appName: resolvedApp,
                title: resolvedTitle,
                quartzBounds: quartzBounds.standardized,
                appKitBounds: quartzRectToAppKit(quartzBounds, primaryScreenHeight: primaryScreenHeight),
                alpha: alpha,
                layer: layer,
                isOnScreen: isOnScreen
            )

            if isEligible(
                candidate,
                excludingPID: excludingPID,
                minimumDimension: minimumDimension,
                allowedLayers: allowedLayers
            ) {
                result.append(candidate)
            }
        }

        return result
    }

    private static func isEligible(
        _ candidate: CaptureWindowCandidate,
        excludingPID: pid_t,
        minimumDimension: CGFloat,
        allowedLayers: ClosedRange<Int>
    ) -> Bool {
        guard candidate.pid != excludingPID else { return false }
        guard candidate.isOnScreen else { return false }
        guard candidate.alpha > 0.01 else { return false }
        guard allowedLayers.contains(candidate.layer) else { return false }
        let bounds = candidate.quartzBounds.standardized
        guard !bounds.isNull, !bounds.isEmpty else { return false }
        guard bounds.width >= minimumDimension, bounds.height >= minimumDimension else { return false }
        return true
    }

    // MARK: - Live ScreenCaptureKit Enumeration & Desktop-Independent Capture

    /// Returns all currently shareable on-screen windows in exact front-to-back z-order
    /// by crossing `SCShareableContent` with `CGWindowListCopyWindowInfo`.
    @MainActor
    public static func fetchShareableWindows(
        excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) async throws -> [CaptureWindowCandidate] {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch {
            if !CGPreflightScreenCaptureAccess() {
                throw CaptureWindowResolverError.permissionDenied
            }
            throw CaptureWindowResolverError.captureFailed(error.localizedDescription)
        }

        var scMeta: [CGWindowID: (appName: String, title: String)] = [:]
        scMeta.reserveCapacity(content.windows.count)
        for window in content.windows where window.isOnScreen {
            let appName = window.owningApplication?.applicationName ?? ""
            let title = window.title ?? ""
            scMeta[window.windowID] = (appName: appName, title: title)
        }

        let rawInfo = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] ?? []

        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0

        return buildCandidates(
            from: rawInfo,
            shareableMetadataByID: scMeta,
            primaryScreenHeight: primaryHeight,
            excludingPID: excludingPID
        )
    }

    /// Captures a single window via `SCContentFilter(desktopIndependentWindow:)` +
    /// `SCScreenshotManager.captureImage`, producing a full native Retina `CGImage`
    /// even when the window is partially occluded by other windows.
    @MainActor
    public static func captureWindow(
        windowID: CGWindowID,
        ignoreShadows: Bool = true
    ) async throws -> CGImage {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch {
            if !CGPreflightScreenCaptureAccess() {
                throw CaptureWindowResolverError.permissionDenied
            }
            throw CaptureWindowResolverError.captureFailed(error.localizedDescription)
        }

        guard let targetWindow = content.windows.first(where: { $0.windowID == windowID }) else {
            throw CaptureWindowResolverError.windowNotFound(windowID)
        }

        let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
        let contentRect = filter.contentRect
        let scale = max(CGFloat(filter.pointPixelScale), 1.0)
        let fallbackRect = targetWindow.frame
        let effectiveWidth = contentRect.width > 0 ? contentRect.width : fallbackRect.width
        let effectiveHeight = contentRect.height > 0 ? contentRect.height : fallbackRect.height

        let config = SCStreamConfiguration()
        config.width = max(1, Int((effectiveWidth * scale).rounded()))
        config.height = max(1, Int((effectiveHeight * scale).rounded()))
        config.showsCursor = false
        config.capturesAudio = false
        config.scalesToFit = false
        config.ignoreShadowsSingleWindow = ignoreShadows

        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            throw CaptureWindowResolverError.captureFailed(error.localizedDescription)
        }
    }
}
