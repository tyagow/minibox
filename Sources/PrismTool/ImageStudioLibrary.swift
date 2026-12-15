import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import MiniBoxCore
import Observation
import UniformTypeIdentifiers

// MARK: - Item

/// One picture of the Estúdio library: an image file in the library folder and a small JSON sidecar beside it.
public struct ImageStudioLibraryItem: Identifiable, Equatable, Hashable, Codable, Sendable {
    public enum Origin: String, Codable, Sendable {
        /// Made by an image engine from a prompt.
        case generated
        /// Made from another version: an engine edit, a crop, a turn, a copy.
        case edited
        /// Dropped in or chosen by the user.
        case imported
        /// The capture the Studio opened with.
        case capture
        /// A file that was already in the folder, for example a PNG saved by an older MiniBox.
        case folder
    }

    public var id: UUID
    /// The image file name inside the library folder.
    public var fileName: String
    /// The name the user gave. Nil shows the prompt or the label.
    public var name: String?
    /// "Original", "v1", "v2"…
    public var label: String
    public var prompt: String?
    public var model: String
    public var provider: String?
    public var ratio: String?
    public var parentID: UUID?
    /// The id of the first picture of the family, so every version of one image is found again.
    public var lineageID: UUID
    public var createdAt: Date
    public var favorite: Bool
    /// When the user last saved or exported it. Pictures saved by an older MiniBox count as saved.
    public var savedAt: Date?
    public var origin: Origin
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// SHA-256 of the file, so the same picture is imported once.
    public var sha256: String?

    public init(id: UUID = UUID(), fileName: String, name: String? = nil, label: String, prompt: String? = nil, model: String,
                provider: String? = nil, ratio: String? = nil, parentID: UUID? = nil, lineageID: UUID? = nil, createdAt: Date = Date(),
                favorite: Bool = false, savedAt: Date? = nil, origin: Origin, pixelWidth: Int, pixelHeight: Int, sha256: String? = nil) {
        self.id = id
        self.fileName = fileName
        self.name = name
        self.label = label
        self.prompt = prompt
        self.model = model
        self.provider = provider
        self.ratio = ratio
        self.parentID = parentID
        self.lineageID = lineageID ?? id
        self.createdAt = createdAt
        self.favorite = favorite
        self.savedAt = savedAt
        self.origin = origin
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sha256 = sha256
    }

    public var isSaved: Bool { savedAt != nil }

    /// The title the library and the canvas show: the user's name, else the first words of the prompt, else the label.
    public var title: String {
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        if let prompt = prompt?.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces), !prompt.isEmpty {
            return prompt.count > 42 ? String(prompt.prefix(40)).trimmingCharacters(in: .whitespaces) + "…" : prompt
        }
        return label
    }

    /// "1600×1000".
    public var sizeLabel: String { "\(pixelWidth)×\(pixelHeight)" }
}

/// What the library shows.
public enum ImageStudioLibraryFilter: String, CaseIterable, Identifiable, Sendable {
    case all, favorites, saved

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "Todas"
        case .favorites: "Favoritas"
        case .saved: "Salvas"
        }
    }
}

/// One day of the library.
public struct ImageStudioLibrarySection: Identifiable, Equatable, Sendable {
    public let id: Date
    public let title: String
    public let items: [ImageStudioLibraryItem]
}

/// What a delete moved to the Trash, so Desfazer can bring it back.
public struct ImageStudioTrashReceipt: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let item: ImageStudioLibraryItem
        public let trashedURL: URL
    }

    public let entries: [Entry]
    public var ids: [UUID] { entries.map(\.item.id) }
}

public enum ImageStudioLibraryError: LocalizedError, Equatable {
    case notAnImage
    case writeFailed(String)
    case missingFile

    public var errorDescription: String? {
        switch self {
        case .notAnImage: "Esse arquivo não é uma imagem."
        case .writeFailed(let reason): "Não consegui salvar: \(reason)"
        case .missingFile: "O arquivo da imagem não existe mais."
        }
    }
}

// MARK: - Library

/// Every picture the Estúdio made or received, kept in one folder that survives a restart.
/// Each version is written the moment it exists: image first, thumbnail, then the sidecar that indexes it.
@MainActor
@Observable
public final class ImageStudioLibrary {
    /// `~/Pictures/MiniBox/Estudio`, or a private temporary folder when the process runs tests.
    public static let shared = ImageStudioLibrary(root: defaultRoot)

    nonisolated static var defaultRoot: URL {
        if isTestProcess {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("minibox.test.estudio.\(testRunID.uuidString)", isDirectory: true)
        }
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures", isDirectory: true)
        return pictures.appendingPathComponent("MiniBox", isDirectory: true).appendingPathComponent("Estudio", isDirectory: true)
    }

    nonisolated static let testRunID = UUID()

    /// Tests never write to the user's Pictures, even through the shared library.
    nonisolated static var isTestProcess: Bool {
        Bundle.allBundles.contains { $0.bundlePath.hasSuffix(".xctest") }
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.processName.contains("xctest")
            || ProcessInfo.processInfo.processName.contains("swiftpm-testing-helper")
    }

    nonisolated static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "webp", "tif", "tiff", "gif"]

    public nonisolated let root: URL
    /// Newest first.
    public private(set) var items: [ImageStudioLibraryItem] = [] {
        didSet { positions = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first }) }
    }
    /// Where each id sits in `items`, so the version strip finds 40 pictures in a library of thousands without a scan each.
    @ObservationIgnored private var positions: [UUID: Int] = [:]
    public private(set) var isLoaded = false
    /// The last file problem, for the sidebar to show in words.
    public var lastError: String?

    @ObservationIgnored let thumbnails: ImageStudioThumbnailCache
    @ObservationIgnored private let trash: @Sendable (URL) throws -> URL?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var removedIDs: Set<UUID> = []
    @ObservationIgnored private var pendingThumbnails: [UUID: Task<Void, Never>] = [:]

    public nonisolated var metaFolder: URL { root.appendingPathComponent(".estudio", isDirectory: true) }
    public nonisolated var thumbnailFolder: URL { metaFolder.appendingPathComponent("miniaturas", isDirectory: true) }
    public nonisolated var exportFolder: URL { root.appendingPathComponent("Exportadas", isDirectory: true) }

    /// Reads a picture file. Memory-mapped by default: opening a 4K family costs a few system calls, and the pages load only
    /// when a picture is drawn. Tests pass a slow loader to prove the main actor stays free.
    public nonisolated let loadData: @Sendable (URL) throws -> Data

    /// `trash` moves a file to the Trash and returns where it went. Tests pass their own folder.
    public init(root: URL, thumbnails: ImageStudioThumbnailCache? = nil,
                trash: (@Sendable (URL) throws -> URL?)? = nil,
                loader: (@Sendable (URL) throws -> Data)? = nil) {
        self.root = root
        self.thumbnails = thumbnails ?? ImageStudioThumbnailCache()
        self.loadData = loader ?? { url in try Data(contentsOf: url, options: .alwaysMapped) }
        self.trash = trash ?? { url in
            var result: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &result)
            return result as URL?
        }
    }

    // MARK: Load

    /// Reads the folder in the background the first time the Estúdio opens.
    public func loadIfNeeded() {
        guard !isLoaded, loadTask == nil else { return }
        let root = root
        loadTask = Task { [weak self] in
            let scanned = await Task.detached(priority: .userInitiated) { Self.scan(root: root) }.value
            guard let self else { return }
            self.merge(scanned)
            self.loadTask = nil
        }
    }

    /// Reads the folder now. Used by tests and after a drop of files that are already inside it.
    public func reloadNow() {
        merge(Self.scan(root: root))
    }

    private func merge(_ scanned: [ImageStudioLibraryItem]) {
        var byID = Dictionary(scanned.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Pictures made while the folder was read stay, and the deleted ones stay gone.
        for item in items { byID[item.id] = item }
        for id in removedIDs { byID[id] = nil }
        items = Self.sorted(Array(byID.values))
        isLoaded = true
    }

    nonisolated static func sorted(_ items: [ImageStudioLibraryItem]) -> [ImageStudioLibraryItem] {
        items.sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id.uuidString > $1.id.uuidString }
    }

    /// Every sidecar of the folder, plus a new sidecar for each image file that has none yet.
    nonisolated static func scan(root: URL) -> [ImageStudioLibraryItem] {
        let fm = FileManager.default
        let meta = root.appendingPathComponent(".estudio", isDirectory: true)
        let decoder = decoder
        guard let files = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey,
                                                                                              .isRegularFileKey],
                                                      options: [.skipsHiddenFiles]) else { return [] }
        let images = files.filter { imageExtensions.contains($0.pathExtension.lowercased()) }
        var sidecars: [String: ImageStudioLibraryItem] = [:]
        if let metaFiles = try? fm.contentsOfDirectory(at: meta, includingPropertiesForKeys: nil) {
            for url in metaFiles where url.pathExtension == "json" {
                guard let data = try? Data(contentsOf: url), let item = try? decoder.decode(ImageStudioLibraryItem.self, from: data) else { continue }
                sidecars[item.fileName] = item
            }
        }
        var result: [ImageStudioLibraryItem] = []
        for url in images {
            if let item = sidecars[url.lastPathComponent] {
                result.append(item)
                continue
            }
            // Index at discovery: a file that was already in the folder gets its sidecar now.
            guard let size = pixelSize(at: url) else { continue }
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            let date = values?.creationDate ?? values?.contentModificationDate ?? Date()
            let item = ImageStudioLibraryItem(fileName: url.lastPathComponent, name: url.deletingPathExtension().lastPathComponent,
                                              label: "Original", model: "Arquivo", createdAt: date, savedAt: date, origin: .folder,
                                              pixelWidth: Int(size.width), pixelHeight: Int(size.height))
            try? writeSidecar(item, meta: meta)
            result.append(item)
        }
        return sorted(result)
    }

    // MARK: Add

    /// Writes a new picture and indexes it at once. Returns the existing item when this id is already in the library.
    @discardableResult
    public func add(imageData: Data, id: UUID = UUID(), label: String, prompt: String? = nil, model: String, provider: String? = nil,
                    ratio: String? = nil, parentID: UUID? = nil, lineageID: UUID? = nil, origin: ImageStudioLibraryItem.Origin,
                    name: String? = nil, createdAt: Date = Date(), favorite: Bool = false) throws -> ImageStudioLibraryItem {
        if let existing = item(id) { return existing }
        guard let size = ChatImageStudioState.pixelSize(of: imageData) else { throw ImageStudioLibraryError.notAnImage }
        let ext = Self.fileExtension(for: imageData)
        let fileName = uniqueFileName(Self.baseName(createdAt: createdAt, label: label, name: name), ext: ext)
        let url = root.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(at: thumbnailFolder, withIntermediateDirectories: true)
            try Self.atomicWrite(imageData, to: url)
        } catch {
            lastError = ImageStudioLibraryError.writeFailed(error.localizedDescription).errorDescription
            throw ImageStudioLibraryError.writeFailed(error.localizedDescription)
        }
        let item = ImageStudioLibraryItem(id: id, fileName: fileName, name: name, label: label, prompt: prompt, model: model,
                                          provider: provider, ratio: ratio, parentID: parentID,
                                          // An edit joins its parent's family even when the caller names no family.
                                          lineageID: lineageID ?? parentID.map { self.item($0)?.lineageID ?? $0 }, createdAt: createdAt,
                                          favorite: favorite, origin: origin, pixelWidth: Int(size.width), pixelHeight: Int(size.height),
                                          sha256: Self.sha256(imageData))
        makeThumbnail(id: id, imageData: imageData)
        do {
            try Self.writeSidecar(item, meta: metaFolder)
        } catch {
            lastError = ImageStudioLibraryError.writeFailed(error.localizedDescription).errorDescription
        }
        removedIDs.remove(id)
        items = Self.sorted(items + [item])
        return item
    }

    /// The thumbnail needs a full decode of the picture, so it is made off the main thread: a 4K result never stalls the window.
    /// The picture and its sidecar are already on disk, so the library survives a restart even before the thumbnail exists.
    private func makeThumbnail(id: UUID, imageData: Data) {
        let url = thumbnailURL(id)
        let task = Task.detached(priority: .utility) { () -> ImageStudioThumbnailCache.Box? in
            guard let thumb = ImageStudioThumbnailCache.makeThumbnail(data: imageData) else { return nil }
            if let jpeg = ImageStudioImageOps.encode(thumb, as: .jpeg, quality: 0.82) {
                try? Self.atomicWrite(jpeg, to: url)
            }
            return ImageStudioThumbnailCache.Box(thumb)
        }
        pendingThumbnails[id] = Task { [weak self] in
            let box = await task.value
            guard let self else { return }
            self.pendingThumbnails[id] = nil
            if self.items.contains(where: { $0.id == id }) {
                if let box { self.thumbnails.store(box.image, id: id) }
            } else {
                // Deleted while the thumbnail was being made: leave no orphan behind.
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// Waits until every thumbnail started so far is made. Tests and previews use it.
    public func waitForThumbnails() async {
        while let next = pendingThumbnails.values.first { await next.value }
    }

    /// Brings image files into the library. A picture already there comes back as it is.
    @discardableResult
    public func importFiles(_ urls: [URL]) -> [ImageStudioLibraryItem] {
        var imported: [ImageStudioLibraryItem] = []
        var needsReload = false
        for url in urls {
            if url.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path {
                needsReload = true
                continue
            }
            guard let data = try? Data(contentsOf: url) else { continue }
            if let item = try? importData(data, name: url.deletingPathExtension().lastPathComponent) { imported.append(item) }
        }
        if needsReload {
            reloadNow()
            let names = Set(urls.map(\.lastPathComponent))
            imported += items.filter { names.contains($0.fileName) }
        }
        return imported
    }

    /// Brings a picture into the library as the first version of a new family.
    @discardableResult
    public func importData(_ data: Data, name: String?, origin: ImageStudioLibraryItem.Origin = .imported) throws -> ImageStudioLibraryItem {
        let hash = Self.sha256(data)
        if let existing = items.first(where: { $0.sha256 == hash }) { return existing }
        guard ChatImageStudioState.pixelSize(of: data) != nil else { throw ImageStudioLibraryError.notAnImage }
        // A format the engines may not read becomes PNG; PNG and JPEG stay as they are.
        let stored: Data
        switch MiniBoxImageGenerationEngine.detectImageMimeType(data) {
        case "image/png", "image/jpeg": stored = data
        default: stored = ImageStudioImageOps.cgImage(from: data).flatMap { ImageStudioImageOps.encode($0, as: .png) } ?? data
        }
        var item = try add(imageData: stored, label: "Original", model: origin == .capture ? "Captura" : "Importada", origin: origin,
                           name: name)
        if item.sha256 != hash {
            item.sha256 = hash
            update(item)
        }
        return item
    }

    // MARK: Read

    public nonisolated func imageURL(_ item: ImageStudioLibraryItem) -> URL { root.appendingPathComponent(item.fileName) }
    public nonisolated func thumbnailURL(_ id: UUID) -> URL { thumbnailFolder.appendingPathComponent(id.uuidString + ".jpg") }
    public nonisolated func sidecarURL(_ id: UUID) -> URL { metaFolder.appendingPathComponent(id.uuidString + ".json") }

    public func item(_ id: UUID) -> ImageStudioLibraryItem? {
        guard let index = positions[id], items.indices.contains(index), items[index].id == id else { return nil }
        return items[index]
    }

    public func imageData(_ item: ImageStudioLibraryItem) -> Data? { try? loadData(imageURL(item)) }

    /// Every version of the family of `item`, oldest first.
    public func lineage(of item: ImageStudioLibraryItem) -> [ImageStudioLibraryItem] {
        Self.familyOrder(items.filter { $0.lineageID == item.lineageID })
    }

    /// Oldest first. On a tie, a parent comes before its children, then v1 before v2.
    nonisolated static func familyOrder(_ family: [ImageStudioLibraryItem]) -> [ImageStudioLibraryItem] {
        let byID = Dictionary(family.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func depth(_ item: ImageStudioLibraryItem) -> Int {
            var count = 0, current = item, seen: Set<UUID> = [item.id]
            while let parent = current.parentID.flatMap({ byID[$0] }), seen.insert(parent.id).inserted {
                count += 1
                current = parent
            }
            return count
        }
        func number(_ label: String) -> Int { Int(label.drop { !$0.isNumber }) ?? 0 }
        let depths = Dictionary(family.map { ($0.id, depth($0)) }, uniquingKeysWith: { first, _ in first })
        return family.sorted { a, b in
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            if depths[a.id] != depths[b.id] { return depths[a.id, default: 0] < depths[b.id, default: 0] }
            if number(a.label) != number(b.label) { return number(a.label) < number(b.label) }
            return a.id.uuidString < b.id.uuidString
        }
    }

    public var favoriteCount: Int { items.lazy.filter(\.favorite).count }
    public var savedCount: Int { items.lazy.filter(\.isSaved).count }

    // MARK: Change

    /// Writes the sidecar of `item` and keeps the list in step.
    public func update(_ item: ImageStudioLibraryItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        do {
            try Self.writeSidecar(item, meta: metaFolder)
            items[index] = item
        } catch {
            lastError = ImageStudioLibraryError.writeFailed(error.localizedDescription).errorDescription
        }
    }

    public func setFavorite(_ id: UUID, _ favorite: Bool) {
        guard var item = item(id), item.favorite != favorite else { return }
        item.favorite = favorite
        update(item)
    }

    public func markSaved(_ id: UUID, at date: Date = Date()) {
        guard var item = item(id) else { return }
        item.savedAt = date
        update(item)
    }

    /// Gives a picture a name and renames its file to match, so Finder shows the same name.
    public func rename(_ id: UUID, to rawName: String) {
        guard var item = item(id) else { return }
        let name = Self.sanitize(rawName)
        item.name = name.isEmpty ? nil : name
        if !name.isEmpty {
            let ext = (item.fileName as NSString).pathExtension
            let target = uniqueFileName(name, ext: ext, ignoring: item.fileName)
            if target != item.fileName {
                do {
                    try FileManager.default.moveItem(at: imageURL(item), to: root.appendingPathComponent(target))
                    item.fileName = target
                } catch {
                    lastError = "Não consegui renomear o arquivo: \(error.localizedDescription)"
                }
            }
        }
        update(item)
    }

    /// Moves the pictures to the Trash. The receipt brings them back.
    @discardableResult
    public func delete(_ ids: [UUID]) -> ImageStudioTrashReceipt? {
        var entries: [ImageStudioTrashReceipt.Entry] = []
        for id in ids {
            guard let item = item(id) else { continue }
            do {
                let trashed = try trash(imageURL(item)) ?? imageURL(item)
                try? FileManager.default.removeItem(at: sidecarURL(id))
                entries.append(.init(item: item, trashedURL: trashed))
                removedIDs.insert(id)
                thumbnails.remove(id)
            } catch {
                lastError = "Não consegui mover para o Lixo: \(error.localizedDescription)"
            }
        }
        guard !entries.isEmpty else { return nil }
        let gone = Set(entries.map(\.item.id))
        items.removeAll { gone.contains($0.id) }
        return ImageStudioTrashReceipt(entries: entries)
    }

    /// Brings deleted pictures back from the Trash with their sidecars.
    @discardableResult
    public func undo(_ receipt: ImageStudioTrashReceipt) -> [ImageStudioLibraryItem] {
        var restored: [ImageStudioLibraryItem] = []
        for entry in receipt.entries {
            var item = entry.item
            let ext = (item.fileName as NSString).pathExtension
            let base = (item.fileName as NSString).deletingPathExtension
            let target = uniqueFileName(base, ext: ext)
            do {
                if FileManager.default.fileExists(atPath: entry.trashedURL.path) {
                    try FileManager.default.moveItem(at: entry.trashedURL, to: root.appendingPathComponent(target))
                } else if !FileManager.default.fileExists(atPath: root.appendingPathComponent(item.fileName).path) {
                    continue
                }
                item.fileName = FileManager.default.fileExists(atPath: root.appendingPathComponent(target).path) ? target : item.fileName
                try Self.writeSidecar(item, meta: metaFolder)
                removedIDs.remove(item.id)
                restored.append(item)
            } catch {
                lastError = "Não consegui desfazer: \(error.localizedDescription)"
            }
        }
        items = Self.sorted(items.filter { item in !restored.contains { $0.id == item.id } } + restored)
        return restored
    }

    // MARK: Export

    /// Writes a copy in `format` at `scale` into `folder` (the Exportadas folder by default) and marks the picture as saved.
    @discardableResult
    public func export(_ item: ImageStudioLibraryItem, format: ImageStudioExportFormat, scale: ImageStudioExportScale,
                       to folder: URL? = nil, fileName: String? = nil) throws -> URL {
        guard let data = imageData(item) else { throw ImageStudioLibraryError.missingFile }
        let target = folder ?? exportFolder
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let encoded = try Self.encodedExport(data, format: format, scale: scale)
        let base = fileName.map { ($0 as NSString).deletingPathExtension } ?? Self.sanitize(item.title)
        let url = target.appendingPathComponent(Self.unique(base.isEmpty ? item.label : base, ext: format.fileExtension, in: target))
        try Self.atomicWrite(encoded, to: url)
        markSaved(item.id)
        return url
    }

    nonisolated static func encodedExport(_ data: Data, format: ImageStudioExportFormat, scale: ImageStudioExportScale) throws -> Data {
        guard var image = ImageStudioImageOps.cgImage(from: data) else { throw ImageStudioLibraryError.notAnImage }
        if scale != .original {
            let size = scale.pixelSize(for: CGSize(width: image.width, height: image.height))
            guard let resized = ImageStudioImageOps.resize(image, to: size) else { throw ImageStudioLibraryError.notAnImage }
            image = resized
        }
        guard let encoded = ImageStudioImageOps.encode(image, as: format.utType, quality: 0.92) else {
            throw ImageStudioLibraryError.writeFailed("formato \(format.title)")
        }
        return encoded
    }

    // MARK: Files

    /// Writes to a hidden temporary file in the same folder, then renames it over the target in one step.
    nonisolated static func atomicWrite(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temp = folder.appendingPathComponent(".tmp-\(UUID().uuidString)-" + url.lastPathComponent)
        try data.write(to: temp, options: [.withoutOverwriting])
        if Darwin.rename(temp.path, url.path) != 0 {
            let code = errno
            try? FileManager.default.removeItem(at: temp)
            throw CocoaError(.fileWriteUnknown, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(code))])
        }
    }

    /// ISO 8601 with milliseconds, so versions made in the same second keep their order after a restart.
    nonisolated static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    /// Reads dates with or without milliseconds.
    nonisolated static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: text) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            if let date = formatter.date(from: text) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Data inválida: \(text)")
        }
        return decoder
    }

    nonisolated static func writeSidecar(_ item: ImageStudioLibraryItem, meta: URL) throws {
        try atomicWrite(try encoder.encode(item), to: meta.appendingPathComponent(item.id.uuidString + ".json"))
    }

    nonisolated static func pixelSize(at url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    nonisolated static func fileExtension(for data: Data) -> String {
        switch MiniBoxImageGenerationEngine.detectImageMimeType(data) {
        case "image/jpeg": "jpg"
        case "image/webp": "webp"
        case "image/gif": "gif"
        default:
            if let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source),
               let ext = UTType(type as String)?.preferredFilenameExtension {
                ext
            } else { "png" }
        }
    }

    nonisolated static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func baseName(createdAt: Date, label: String, name: String?) -> String {
        if let name, !sanitize(name).isEmpty { return sanitize(name) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Estudio \(formatter.string(from: createdAt)) \(sanitize(label))"
    }

    /// A file name without path separators, colons, leading dots or control characters, at most 80 characters.
    nonisolated static func sanitize(_ raw: String) -> String {
        let cleaned = raw.unicodeScalars.map { scalar -> String in
            if CharacterSet.controlCharacters.contains(scalar) || "/:\\".unicodeScalars.contains(scalar) { return " " }
            return String(scalar)
        }.joined()
        var name = cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while name.hasPrefix(".") { name.removeFirst() }
        return String(name.prefix(80)).trimmingCharacters(in: .whitespaces)
    }

    private func uniqueFileName(_ base: String, ext: String, ignoring current: String? = nil) -> String {
        Self.unique(base, ext: ext, in: root, ignoring: current)
    }

    nonisolated static func unique(_ base: String, ext: String, in folder: URL, ignoring current: String? = nil) -> String {
        let fm = FileManager.default
        var candidate = ext.isEmpty ? base : "\(base).\(ext)"
        var counter = 2
        while candidate != current, fm.fileExists(atPath: folder.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            counter += 1
        }
        return candidate
    }

    // MARK: Search and days

    /// The items that match every word of `query` (no accents, no case) and the filter.
    nonisolated static func filter(_ items: [ImageStudioLibraryItem], query: String, filter: ImageStudioLibraryFilter) -> [ImageStudioLibraryItem] {
        let words = fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        return items.filter { item in
            switch filter {
            case .all: break
            case .favorites: guard item.favorite else { return false }
            case .saved: guard item.isSaved else { return false }
            }
            guard !words.isEmpty else { return true }
            let haystack = fold([item.name, item.prompt, item.model, item.label, item.fileName].compactMap { $0 }.joined(separator: " "))
            return words.allSatisfy(haystack.contains)
        }
    }

    nonisolated static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "pt_BR"))
    }

    /// Groups items (newest first) by day: "Hoje", "Ontem", then "sex., 12 de dez.".
    nonisolated static func sections(_ items: [ImageStudioLibraryItem], now: Date = Date(),
                                     calendar: Calendar = .current) -> [ImageStudioLibrarySection] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let today = calendar.startOfDay(for: now)
        var order: [Date] = []
        var groups: [Date: [ImageStudioLibraryItem]] = [:]
        for item in sorted(items) {
            let day = calendar.startOfDay(for: item.createdAt)
            if groups[day] == nil { order.append(day) }
            groups[day, default: []].append(item)
        }
        return order.map { day in
            let title: String
            if day == today {
                title = "Hoje"
            } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), day == yesterday {
                title = "Ontem"
            } else {
                let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: today)
                formatter.setLocalizedDateFormatFromTemplate(sameYear ? "EEE d MMM" : "d MMM yyyy")
                title = formatter.string(from: day)
            }
            return ImageStudioLibrarySection(id: day, title: title, items: groups[day] ?? [])
        }
    }
}

// MARK: - Export options

public enum ImageStudioExportFormat: String, CaseIterable, Identifiable, Sendable {
    case png, jpeg, heic

    public var id: String { rawValue }
    public var title: String { rawValue.uppercased() }
    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
    public var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        }
    }
}

/// 1x is half the pixels (the size of a Retina capture on screen), 2x doubles them, Original keeps them.
public enum ImageStudioExportScale: String, CaseIterable, Identifiable, Sendable {
    case oneX = "1x", twoX = "2x", original

    public var id: String { rawValue }
    public var title: String { self == .original ? "Original" : rawValue }
    public var detail: String {
        switch self {
        case .oneX: "Metade dos pixels, tamanho de tela"
        case .twoX: "O dobro dos pixels"
        case .original: "Os pixels como estão"
        }
    }

    public func pixelSize(for size: CGSize) -> CGSize {
        let factor: CGFloat = switch self {
        case .oneX: 0.5
        case .twoX: 2
        case .original: 1
        }
        return CGSize(width: max(1, (size.width * factor).rounded()), height: max(1, (size.height * factor).rounded()))
    }
}

// MARK: - Selection

/// Click, ⌘-click and ⇧-click in the library grid. Pure, so it is tested without a window.
public struct ImageStudioLibrarySelection: Equatable, Sendable {
    public var ids: Set<UUID> = []
    public var anchor: UUID?

    public init(ids: Set<UUID> = [], anchor: UUID? = nil) {
        self.ids = ids
        self.anchor = anchor
    }

    public enum Modifier: Sendable { case none, command, shift }

    /// Applies a click on `id`, with `ordered` the visible order of the grid. Returns true when the click opens the picture.
    @discardableResult
    public mutating func click(_ id: UUID, modifier: Modifier, ordered: [UUID]) -> Bool {
        switch modifier {
        case .none:
            ids = [id]
            anchor = id
            return true
        case .command:
            if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
            anchor = id
            return false
        case .shift:
            guard let anchor, let from = ordered.firstIndex(of: anchor), let to = ordered.firstIndex(of: id) else {
                ids = [id]
                self.anchor = id
                return true
            }
            ids.formUnion(ordered[min(from, to)...max(from, to)])
            return false
        }
    }

    public var isMultiple: Bool { ids.count > 1 }
}

// MARK: - Thumbnails

/// Small decoded pictures for the grid and the version strip, kept in memory and on disk.
public final class ImageStudioThumbnailCache: @unchecked Sendable {
    /// Boxes a CGImage so it crosses actors.
    final class Box: @unchecked Sendable {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    nonisolated static let maxPixel = 360
    private let cache = NSCache<NSString, Box>()

    public init() { cache.countLimit = 1200 }

    public func cached(_ id: UUID) -> CGImage? { cache.object(forKey: id.uuidString as NSString)?.image }
    public func store(_ image: CGImage, id: UUID) { cache.setObject(Box(image), forKey: id.uuidString as NSString) }
    public func remove(_ id: UUID) { cache.removeObject(forKey: id.uuidString as NSString) }

    /// The thumbnail file if it exists, else one made from the image and written for the next launch.
    public func load(id: UUID, imageURL: URL, thumbnailURL: URL) async -> CGImage? {
        if let cached = cached(id) { return cached }
        let box = await Task.detached(priority: .utility) { () -> Box? in
            if let source = CGImageSourceCreateWithURL(thumbnailURL as CFURL, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) { return Box(image) }
            guard let image = Self.makeThumbnail(url: imageURL) else { return nil }
            if let jpeg = ImageStudioImageOps.encode(image, as: .jpeg, quality: 0.82) {
                try? ImageStudioLibrary.atomicWrite(jpeg, to: thumbnailURL)
            }
            return Box(image)
        }.value
        guard let box else { return nil }
        cache.setObject(box, forKey: id.uuidString as NSString)
        return box.image
    }

    /// A thumbnail made from data in memory, for versions that are not on disk.
    public func load(id: UUID, data: Data) async -> CGImage? {
        if let cached = cached(id) { return cached }
        let box = await Task.detached(priority: .utility) { Self.makeThumbnail(data: data).map(Box.init) }.value
        guard let box else { return nil }
        cache.setObject(box, forKey: id.uuidString as NSString)
        return box.image
    }

    static var options: CFDictionary { [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixel] as CFDictionary }

    public static func makeThumbnail(data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    public static func makeThumbnail(url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
}
