import Foundation
import MiniBoxCore
import Observation

// MARK: - Workspace & Saved Project Models

public struct PrismSavedProject: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var path: String
    public var lastUsedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        path: String,
        lastUsedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.lastUsedAt = lastUsedAt
    }
}

public struct PrismWorkspaceEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let relativePath: String
    public let fullPath: String
    public let isDirectory: Bool
    public let fileSize: Int64?

    public init(
        id: String,
        name: String,
        relativePath: String,
        fullPath: String,
        isDirectory: Bool,
        fileSize: Int64? = nil
    ) {
        self.id = id
        self.name = name
        self.relativePath = relativePath
        self.fullPath = fullPath
        self.isDirectory = isDirectory
        self.fileSize = fileSize
    }
}

// MARK: - Persistent Workspace & Project Store

@MainActor
@Observable
public final class PrismWorkspaceStore {
    public static let shared = PrismWorkspaceStore()

    public nonisolated static let savedProjectsKey = "minibox.prism.savedProjects"
    public nonisolated static let recentFoldersKey = "minibox.prism.recentFolders"
    public nonisolated static let autoPiFullPowerKey = "minibox.prism.autoPiFullPower"
    /// The folder a new chat starts with. Off (absent) by default.
    public nonisolated static let defaultFolderKey = "minibox.prism.defaultFolder"
    public nonisolated static let maxRecentFolders = 12

    private nonisolated static let ignoredDirectoryNames: Set<String> = [
        ".git",
        ".build",
        "node_modules",
        "DerivedData",
        ".DS_Store",
        ".swiftpm"
    ]

    private nonisolated static let keyProjectFiles: [String] = [
        "AGENTS.md",
        "CLAUDE.md",
        "README.md",
        "Package.swift",
        "package.json"
    ]

    public private(set) var savedProjects: [PrismSavedProject] = []
    public private(set) var recentFolders: [String] = []
    public var autoActivatePiOnFolderAttach: Bool {
        didSet {
            defaults.set(autoActivatePiOnFolderAttach, forKey: Self.autoPiFullPowerKey)
        }
    }

    /// The folder every new chat starts with, or nil. A folder that no longer exists counts as nil.
    public private(set) var defaultFolder: String?

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.autoPiFullPowerKey) == nil {
            self.autoActivatePiOnFolderAttach = true
        } else {
            self.autoActivatePiOnFolderAttach = defaults.bool(forKey: Self.autoPiFullPowerKey)
        }
        loadSavedProjects()
        loadRecentFolders()
        defaultFolder = defaults.string(forKey: Self.defaultFolderKey).flatMap { Self.validateDirectory($0)?.path }
    }

    /// Sets or clears the folder new chats start with. A path that is not a folder clears nothing and sets nothing.
    public func setDefaultFolder(_ path: String?) {
        guard let path else {
            defaultFolder = nil
            defaults.removeObject(forKey: Self.defaultFolderKey)
            return
        }
        guard let url = Self.validateDirectory(path) else { return }
        defaultFolder = url.path
        defaults.set(url.path, forKey: Self.defaultFolderKey)
    }

    /// True when `path` is the default folder.
    public func isDefaultFolder(_ path: String?) -> Bool {
        guard let path, let defaultFolder else { return false }
        return Self.normalizedDirectoryPath(path) == Self.normalizedDirectoryPath(defaultFolder)
    }

    // MARK: - Saved Projects & Recents Mutations

    public func pinProject(path: String, name: String? = nil) {
        guard let validURL = Self.validateDirectory(path) else { return }
        let normalized = validURL.path
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName: String = {
            if let trimmedName, !trimmedName.isEmpty {
                return trimmedName
            }
            let last = validURL.lastPathComponent
            return last.isEmpty ? "/" : last
        }()

        if let existingIdx = savedProjects.firstIndex(where: { Self.normalizedDirectoryPath($0.path) == normalized }) {
            var updated = savedProjects.remove(at: existingIdx)
            if let trimmedName, !trimmedName.isEmpty {
                updated.name = trimmedName
            }
            updated.path = normalized
            updated.lastUsedAt = Date()
            savedProjects.insert(updated, at: 0)
        } else {
            let project = PrismSavedProject(
                name: resolvedName,
                path: normalized,
                lastUsedAt: Date()
            )
            savedProjects.insert(project, at: 0)
        }
        persistSavedProjects()
    }

    public func unpinProject(path: String) {
        let normalized = Self.normalizedDirectoryPath(path)
        let before = savedProjects.count
        savedProjects.removeAll { Self.normalizedDirectoryPath($0.path) == normalized }
        if savedProjects.count != before {
            persistSavedProjects()
        }
    }

    public func isPinned(path: String) -> Bool {
        let normalized = Self.normalizedDirectoryPath(path)
        guard !normalized.isEmpty else { return false }
        return savedProjects.contains { Self.normalizedDirectoryPath($0.path) == normalized }
    }

    public func recordRecentFolder(_ path: String) {
        guard let validURL = Self.validateDirectory(path) else { return }
        let normalized = validURL.path

        var updated = recentFolders.filter { Self.normalizedDirectoryPath($0) != normalized }
        updated.insert(normalized, at: 0)
        if updated.count > Self.maxRecentFolders {
            updated = Array(updated.prefix(Self.maxRecentFolders))
        }
        recentFolders = updated
        defaults.set(recentFolders, forKey: Self.recentFoldersKey)

        if let pinnedIdx = savedProjects.firstIndex(where: { Self.normalizedDirectoryPath($0.path) == normalized }) {
            savedProjects[pinnedIdx].lastUsedAt = Date()
            persistSavedProjects()
        }
    }

    // MARK: - Nonisolated Filesystem & Security Helpers

    public nonisolated static func validateDirectory(_ rawPath: String) -> URL? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
              isDir.boolValue else {
            return nil
        }
        return url
    }

    public nonisolated static func shortDisplayPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let normalizedHome = home.hasSuffix("/") && home.count > 1 ? String(home.dropLast()) : home
        if trimmed == normalizedHome {
            return "~"
        }
        if trimmed.hasPrefix(normalizedHome + "/") {
            return "~" + String(trimmed.dropFirst(normalizedHome.count))
        }
        return trimmed
    }

    public nonisolated static func isPiCLIInstalled() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/pi",
            "/opt/homebrew/bin/pi",
            "/usr/local/bin/pi",
            "/usr/bin/pi"
        ]
        return candidates.contains { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public nonisolated static func listDirectoryEntries(
        at path: String,
        maxEntries: Int = 80
    ) -> [PrismWorkspaceEntry] {
        guard let dirURL = validateDirectory(path) else { return [] }
        let limit = max(1, maxEntries)
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: keys,
            options: []
        ) else {
            return []
        }

        var entries: [PrismWorkspaceEntry] = []
        entries.reserveCapacity(min(urls.count, limit))

        for itemURL in urls {
            let name = itemURL.lastPathComponent
            if name.isEmpty || ignoredDirectoryNames.contains(name) {
                continue
            }
            let values = try? itemURL.resourceValues(forKeys: Set(keys))
            let isDirectory = values?.isDirectory ?? false
            let fileSize: Int64? = isDirectory ? nil : values?.fileSize.map(Int64.init)
            let standardized = itemURL.standardizedFileURL
            entries.append(
                PrismWorkspaceEntry(
                    id: name,
                    name: name,
                    relativePath: name,
                    fullPath: standardized.path,
                    isDirectory: isDirectory,
                    fileSize: fileSize
                )
            )
        }

        entries.sort { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        if entries.count > limit {
            return Array(entries.prefix(limit))
        }
        return entries
    }

    public nonisolated static func parentDirectory(of path: String) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        guard url.path != "/" else { return nil }
        let parent = url.deletingLastPathComponent().standardizedFileURL
        guard parent.path != url.path else { return nil }
        return parent.path
    }

    /// Resolves a relative file path strictly inside `workspacePath`, blocking `../` traversal,
    /// absolute paths, and symlink escapes outside the workspace root. Skips binary files and caps length.
    public nonisolated static func resolveSafeReferencedFile(
        relativePath: String,
        inside workspacePath: String,
        maxCharacters: Int = 12_000
    ) -> String? {
        var cleaned = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("@") {
            cleaned.removeFirst()
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty,
              !cleaned.hasPrefix("/"),
              !cleaned.hasPrefix("~") else {
            return nil
        }

        guard let workspaceURL = validateDirectory(workspacePath) else {
            return nil
        }

        let canonicalRoot = workspaceURL.resolvingSymlinksInPath().standardizedFileURL
        let candidateURL = canonicalRoot.appendingPathComponent(cleaned).standardizedFileURL
        let canonicalTarget = candidateURL.resolvingSymlinksInPath().standardizedFileURL

        let rootPrefix = canonicalRoot.path == "/" ? "/" : canonicalRoot.path + "/"
        guard canonicalTarget.path.hasPrefix(rootPrefix) else {
            return nil
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonicalTarget.path, isDirectory: &isDir),
              !isDir.boolValue else {
            return nil
        }

        // Security/Stability: reject named pipes (FIFOs), sockets, and special device files
        // so opening the path synchronously can never block the shared runner indefinitely.
        guard let resourceValues = try? canonicalTarget.resourceValues(forKeys: [.isRegularFileKey]),
              resourceValues.isRegularFile == true else {
            return nil
        }

        let safeMaxChars = max(1, maxCharacters)
        let maxReadBytes = min(max(safeMaxChars * 4 + 1024, 65_536), 512_000)

        guard let handle = try? FileHandle(forReadingFrom: canonicalTarget) else {
            return nil
        }
        defer { try? handle.close() }

        guard let rawData = try? handle.read(upToCount: maxReadBytes) else {
            return nil
        }
        if rawData.isEmpty {
            return ""
        }

        // Reject binary files (NUL byte in initial probe window)
        let probeLength = min(rawData.count, 8_192)
        if rawData.prefix(probeLength).contains(0) {
            return nil
        }

        guard let text = decodeUTF8WithBoundaryTrim(rawData) else {
            return nil
        }

        let wasByteTruncated = rawData.count == maxReadBytes
        if text.count > safeMaxChars {
            return String(text.prefix(safeMaxChars)) + "\n[truncated]"
        }
        if wasByteTruncated {
            return text + "\n[truncated]"
        }
        return text
    }

    /// Extracts `@relative/path` file mentions from a user prompt (avoiding email addresses).
    public nonisolated static func extractReferencedFilePaths(from prompt: String) -> [String] {
        let pattern = #"(?:^|[\s(\["'])@([A-Za-z0-9._/\-]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsRange = NSRange(prompt.startIndex..., in: prompt)
        let matches = regex.matches(in: prompt, range: nsRange)

        var seen: Set<String> = []
        var result: [String] = []
        let trimPunctuation = CharacterSet(charactersIn: ".,:;)]\"'?!}")

        for match in matches {
            guard match.numberOfRanges >= 2,
                  let range = Range(match.range(at: 1), in: prompt) else { continue }
            let raw = String(prompt[range]).trimmingCharacters(in: trimPunctuation)
            guard !raw.isEmpty, !seen.contains(raw) else { continue }
            seen.insert(raw)
            result.append(raw)
            if result.count >= 6 { break }
        }
        return result
    }

    /// Builds a concise read-only workspace snapshot for HTTP models: directory path, top-level tree,
    /// key project files (`AGENTS.md`, `CLAUDE.md`, `README.md`, `Package.swift`, `package.json`),
    /// and any `@relative/path` files referenced in `prompt`.
    public nonisolated static func buildReadOnlyContextSnapshot(
        for workspacePath: String,
        prompt: String? = nil,
        maxCharacters: Int = 12_000
    ) -> String? {
        guard let dirURL = validateDirectory(workspacePath) else { return nil }
        let safeMax = max(512, maxCharacters)
        let shortPath = shortDisplayPath(dirURL.path)

        var sections: [String] = []
        sections.append(
            """
            WORKSPACE CONTEXT (Read-Only Snapshot — HTTP Mode)
            Directory: \(shortPath) (\(dirURL.path))
            """
        )

        let entries = listDirectoryEntries(at: dirURL.path, maxEntries: 50)
        if !entries.isEmpty {
            let treeLines = entries.map { entry in
                entry.isDirectory ? "- \(entry.name)/" : "- \(entry.name)"
            }.joined(separator: "\n")
            sections.append("### Top-Level Files & Folders\n\(treeLines)")
        }

        var includedFiles: Set<String> = []
        var usedCharacters = sections.reduce(0) { $0 + $1.count + 2 }

        // Include explicitly @referenced files first so user-selected files always get priority budget
        if let prompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let mentions = extractReferencedFilePaths(from: prompt)
            for mention in mentions {
                let remaining = safeMax - usedCharacters - 200
                guard remaining > 200 else { break }
                if let content = resolveSafeReferencedFile(
                    relativePath: mention,
                    inside: dirURL.path,
                    maxCharacters: min(4_000, remaining)
                ) {
                    let block = "### Referenced File: @\(mention)\n```\n\(content)\n```"
                    sections.append(block)
                    usedCharacters += block.count + 2
                    includedFiles.insert(mention)
                }
            }
        }

        // Include key project documentation / manifest excerpts if budget remains
        for fileName in keyProjectFiles where !includedFiles.contains(fileName) {
            let remaining = safeMax - usedCharacters - 200
            guard remaining > 240 else { break }
            if let content = resolveSafeReferencedFile(
                relativePath: fileName,
                inside: dirURL.path,
                maxCharacters: min(2_200, remaining)
            ), !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let block = "### Project File: \(fileName)\n\(content)"
                sections.append(block)
                usedCharacters += block.count + 2
                includedFiles.insert(fileName)
            }
        }

        let combined = sections.joined(separator: "\n\n")
        if combined.count > safeMax {
            let suffix = "\n\n[workspace context truncated]"
            let keep = max(0, safeMax - suffix.count)
            return String(combined.prefix(keep)) + suffix
        }
        return combined
    }

    // MARK: - Private Helpers

    nonisolated static func normalizedDirectoryPath(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let expanded = (trimmed as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    private nonisolated static func decodeUTF8WithBoundaryTrim(_ data: Data) -> String? {
        if let str = String(data: data, encoding: .utf8) {
            return str
        }
        // If byte cap split a multi-byte UTF-8 sequence at the tail, trim up to 3 bytes
        for trim in 1...min(3, data.count) {
            if let str = String(data: data.dropLast(trim), encoding: .utf8) {
                return str
            }
        }
        return nil
    }

    private func loadSavedProjects() {
        guard let data = defaults.data(forKey: Self.savedProjectsKey) else {
            savedProjects = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([PrismSavedProject].self, from: data) {
            savedProjects = decoded
        } else {
            savedProjects = []
        }
    }

    private func persistSavedProjects() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let encoded = try? encoder.encode(savedProjects) {
            defaults.set(encoded, forKey: Self.savedProjectsKey)
        }
    }

    private func loadRecentFolders() {
        recentFolders = defaults.stringArray(forKey: Self.recentFoldersKey) ?? []
    }
}
