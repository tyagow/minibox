import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Observation

public enum SnapShotPreferences {
    public static let showsCursorKey = "minibox.snapshot.showsCursor"
    public static let playSoundKey = "minibox.snapshot.playSound"
    public static let alsoCopyOnSaveKey = "minibox.snapshot.alsoCopyOnSave"
    public static let autoSaveEnabledKey = "minibox.snapshot.autoSaveEnabled"
    public static let saveFolderKey = "minibox.snapshot.saveFolder"

    public static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            showsCursorKey: false,
            playSoundKey: true,
            alsoCopyOnSaveKey: true,
            autoSaveEnabledKey: true
        ])
    }
}

public struct SavedScreenshot: Identifiable, Equatable, Sendable {
    public let id: String
    public let url: URL
    public let filename: String
    public let createdAt: Date
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let fileSizeBytes: Int64

    public init(
        id: String,
        url: URL,
        filename: String,
        createdAt: Date,
        pixelWidth: Int,
        pixelHeight: Int,
        fileSizeBytes: Int64
    ) {
        self.id = id
        self.url = url
        self.filename = filename
        self.createdAt = createdAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fileSizeBytes = fileSizeBytes
    }

    public var dimensionsLabel: String {
        if pixelWidth > 0 && pixelHeight > 0 {
            return "\(pixelWidth) × \(pixelHeight)"
        }
        return "PNG"
    }

    public var fileSizeLabel: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }
}

@MainActor
@Observable
public final class SnapShotStorage {
    public static let shared = SnapShotStorage()

    public private(set) var items: [SavedScreenshot] = []
    public private(set) var folderURL: URL

    private let defaults: UserDefaults
    private let fileManager: FileManager

    public init(defaults: UserDefaults = .standard, fileManager: FileManager = .default, customFolder: URL? = nil) {
        self.defaults = defaults
        self.fileManager = fileManager
        if let customFolder {
            self.folderURL = customFolder
        } else {
            self.folderURL = Self.resolveFolder(defaults: defaults, fileManager: fileManager)
        }
        ensureFolderExists()
        reload()
    }

    /// Pure filter helper: trims the query and matches `filename` or `dimensionsLabel` case-insensitively.
    /// An empty or whitespace-only query returns the items unchanged.
    nonisolated public static func filterItems(_ items: [SavedScreenshot], query: String) -> [SavedScreenshot] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        let needle = trimmed.lowercased()
        return items.filter {
            $0.filename.lowercased().contains(needle) || $0.dimensionsLabel.lowercased().contains(needle)
        }
    }

    /// Pure selection resolver: keeps `current` when it is still visible (matched by `id` or `url`),
    /// otherwise falls back to the first visible item, or nil when nothing is visible.
    nonisolated public static func resolvedSelection(
        current: SavedScreenshot?,
        in visibleItems: [SavedScreenshot]
    ) -> SavedScreenshot? {
        guard let current else { return visibleItems.first }
        return visibleItems.first(where: { $0.id == current.id || $0.url == current.url }) ?? visibleItems.first
    }

    public static func defaultLibraryFolder(fileManager: FileManager = .default) -> URL {
        let pictures = fileManager.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Pictures", isDirectory: true)
        return pictures
            .appendingPathComponent("MiniBox", isDirectory: true)
            .appendingPathComponent("SnapShot", isDirectory: true)
    }

    private static func resolveFolder(defaults: UserDefaults, fileManager: FileManager) -> URL {
        if let savedPath = defaults.string(forKey: SnapShotPreferences.saveFolderKey), !savedPath.isEmpty {
            return URL(fileURLWithPath: savedPath, isDirectory: true)
        }
        return defaultLibraryFolder(fileManager: fileManager)
    }

    public var isAutoSaveEnabled: Bool {
        if defaults.object(forKey: SnapShotPreferences.autoSaveEnabledKey) == nil {
            return true
        }
        return defaults.bool(forKey: SnapShotPreferences.autoSaveEnabledKey)
    }

    public func setAutoSaveEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: SnapShotPreferences.autoSaveEnabledKey)
    }

    public func setFolder(_ url: URL) {
        folderURL = url
        defaults.set(url.path, forKey: SnapShotPreferences.saveFolderKey)
        ensureFolderExists()
        reload()
    }

    public func resetToDefaultFolder() {
        defaults.removeObject(forKey: SnapShotPreferences.saveFolderKey)
        folderURL = Self.defaultLibraryFolder(fileManager: fileManager)
        ensureFolderExists()
        reload()
    }

    public func ensureFolderExists() {
        try? fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
    }

    /// Saves a screenshot into the library folder with a unique timestamped filename and updates `items`.
    @discardableResult
    public func saveToLibrary(_ image: CGImage) throws -> SavedScreenshot {
        ensureFolderExists()
        let baseName = ScreenCaptureService.defaultFilename()
        var targetURL = folderURL.appendingPathComponent(baseName)

        // Avoid collisions if two captures happen in the same second
        var suffix = 2
        while fileManager.fileExists(atPath: targetURL.path) {
            let stem = (baseName as NSString).deletingPathExtension
            targetURL = folderURL.appendingPathComponent("\(stem)_\(suffix).png")
            suffix += 1
        }

        try ScreenCaptureService.savePNG(image, to: targetURL)
        reload()

        if let saved = items.first(where: { $0.url.standardizedFileURL == targetURL.standardizedFileURL }) {
            return saved
        }
        let attrs = try? fileManager.attributesOfItem(atPath: targetURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return SavedScreenshot(
            id: targetURL.path,
            url: targetURL,
            filename: targetURL.lastPathComponent,
            createdAt: Date(),
            pixelWidth: image.width,
            pixelHeight: image.height,
            fileSizeBytes: size
        )
    }

    /// Auto-saves if enabled; silently returns nil on failure so copy/pin never blocks.
    @discardableResult
    public func autoSaveIfEnabled(_ image: CGImage) -> SavedScreenshot? {
        guard isAutoSaveEnabled else { return nil }
        return try? saveToLibrary(image)
    }

    public func reload() {
        ensureFolderExists()
        let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let urls = try? fileManager.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            items = []
            return
        }

        let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp"]
        var loaded: [SavedScreenshot] = []

        for url in urls where imageExtensions.contains(url.pathExtension.lowercased()) {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile != false else { continue }
            let date = values?.creationDate ?? values?.contentModificationDate ?? Date.distantPast
            let bytes = Int64(values?.fileSize ?? 0)
            let dims = Self.readImageDimensions(at: url)
            loaded.append(SavedScreenshot(
                id: url.path,
                url: url,
                filename: url.lastPathComponent,
                createdAt: date,
                pixelWidth: dims.width,
                pixelHeight: dims.height,
                fileSizeBytes: bytes
            ))
        }

        loaded.sort { $0.createdAt > $1.createdAt }
        items = loaded
    }

    public func loadCGImage(for item: SavedScreenshot) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    public func loadThumbnail(for item: SavedScreenshot, maxPixelSize: Int = 480) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
    }

    public func delete(_ item: SavedScreenshot) {
        do {
            try fileManager.trashItem(at: item.url, resultingItemURL: nil)
        } catch {
            try? fileManager.removeItem(at: item.url)
        }
        reload()
    }

    public func openFolderInFinder() {
        ensureFolderExists()
        let opened = NSWorkspace.shared.open(folderURL)
        if !opened {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folderURL.path)
        }
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            finder.activate()
        }
    }

    public func revealInFinder(_ item: SavedScreenshot) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    private static func readImageDimensions(at url: URL) -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            return (0, 0)
        }
        return (w, h)
    }
}
