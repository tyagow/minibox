import CryptoKit
import Darwin
import Foundation
import Observation

@MainActor @Observable
public final class MiniBoxContextVault {
    public static let shared = MiniBoxContextVault()
    public nonisolated static let byteLimit = 65_536
    public nonisolated static let injectionByteLimit = 12_000
    public nonisolated static let mergedByteLimit = 24_000
    public nonisolated static let characterLimit = injectionByteLimit

    public struct Entry: Identifiable, Codable, Equatable, Sendable {
        public enum Kind: String, Codable, CaseIterable, Sendable {
            case context = "Contexto", persona = "Persona", policy = "Política", skill = "Skill"
        }
        public var id = UUID().uuidString
        public var title: String
        public var body: String
        public var kind: Kind
        public var path: String?
        public var contentHash: String = ""
        public var pinned = false
        public var enabled = false

        public init(title: String, body: String, kind: Kind = .context) {
            self.title = title
            self.body = body
            self.kind = kind
            self.contentHash = MiniBoxContextVault.sha256Hex(body)
        }

        private enum CodingKeys: String, CodingKey {
            case id, title, body, kind, path, contentHash, pinned, enabled
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
            title = try c.decode(String.self, forKey: .title)
            body = try c.decode(String.self, forKey: .body)
            kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .context
            path = try c.decodeIfPresent(String.self, forKey: .path)
            contentHash = try c.decodeIfPresent(String.self, forKey: .contentHash) ?? MiniBoxContextVault.sha256Hex(body)
            pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        }
    }

    public nonisolated static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public nonisolated static func truncateUTF8(_ text: String, maxBytes: Int) -> (value: String, truncated: Bool) {
        guard maxBytes > 0 else { return ("", !text.isEmpty) }
        let utf8 = text.utf8
        if utf8.count <= maxBytes { return (text, false) }
        var end = utf8.index(utf8.startIndex, offsetBy: maxBytes)
        while end > utf8.startIndex, end.samePosition(in: text) == nil {
            end = utf8.index(before: end)
        }
        return (String(text[..<end]), true)
    }

    private struct Library: Codable {
        var blocks: [Entry] = []
        var directories = ["~/.claude/skills", "~/.agents/skills"]
        var pinnedPaths: Set<String> = []
    }

    private static let key = "minibox.core.contextVault.library"
    private let defaults: UserDefaults
    private var library: Library
    private var files: [Entry] = []
    private var workspaces: [String] = []
    private var scanID = UUID()
    public private(set) var scanning = false
    public var directories: [String] { library.directories }
    public var entries: [Entry] {
        (library.blocks + files).sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            if $0.title == $1.title { return $0.id < $1.id }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        library = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Library.self, from: $0) } ?? Library()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(library), forKey: Self.key)
    }

    public func upsert(_ entry: Entry) {
        guard entry.path == nil, entry.kind != .skill, !entry.title.isEmpty, !entry.body.isEmpty,
              entry.title.count <= 80, entry.body.utf8.count <= Self.byteLimit else { return }
        var normalized = entry
        normalized.contentHash = Self.sha256Hex(entry.body)
        library.blocks.removeAll { $0.id == normalized.id }
        library.blocks.append(normalized)
        save()
    }

    public func remove(_ id: String) {
        library.blocks.removeAll { $0.id == id }
        save()
    }

    public func toggle(_ entry: Entry, pin: Bool = false) {
        if let i = files.firstIndex(where: { $0.id == entry.id }) {
            if pin {
                files[i].pinned.toggle()
                if files[i].pinned { library.pinnedPaths.insert(entry.id) }
                else { library.pinnedPaths.remove(entry.id) }
            } else {
                // When enabling a discovered file, verify the caller reviewed the exact current contentHash.
                if !files[i].enabled && files[i].contentHash != entry.contentHash {
                    return
                }
                files[i].enabled.toggle()
                return
            }
        } else if let i = library.blocks.firstIndex(where: { $0.id == entry.id }) {
            if pin { library.blocks[i].pinned.toggle() }
            else { library.blocks[i].enabled.toggle() }
        }
        save()
    }

    public func setDirectories(_ paths: [String]) {
        library.directories = paths
        save()
        refresh()
    }

    public func refresh(workspaces paths: [String]? = nil) {
        if let paths { workspaces = paths }
        let roots = directories.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        let projects = workspaces.map { URL(fileURLWithPath: $0) }
        let request = UUID()
        scanID = request
        scanning = true
        Task {
            let found = await Task.detached(priority: .utility) {
                Self.discover(roots: roots, workspaces: projects)
            }.value
            guard scanID == request else { return }
            // Bind consent strictly to the reviewed content hash: if a skill file changed on disk,
            // it MUST be disabled until the user explicitly reviews and re-enables it.
            let activeHashes = Dictionary(
                uniqueKeysWithValues: files.filter(\.enabled).map { ($0.id, $0.contentHash) }
            )
            files = found.map { file in
                var result = file
                result.enabled = (activeHashes[file.id] == file.contentHash)
                result.pinned = library.pinnedPaths.contains(file.id)
                return result
            }
            scanning = false
        }
    }

    // Workspace roots are shallow. Only explicit library directories are walked recursively.
    public nonisolated static func discover(roots: [URL], workspaces: [URL] = []) -> [Entry] {
        let names = ["AGENTS.md", "CLAUDE.md", "SKILL.md"]
        var found: [Entry] = []
        var seen = Set<String>()
        func inspect(_ url: URL) {
            guard names.contains(url.lastPathComponent), seen.insert(url.path).inserted,
                  found.count < 256 else { return }
            let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
            guard fd >= 0 else { return }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                  info.st_nlink == 1, info.st_size > 0, info.st_size <= byteLimit,
                  let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: byteLimit + 1),
                  data.count == info.st_size, !data.contains(0),
                  let text = String(data: data, encoding: .utf8) else { return }
            let skill = url.lastPathComponent == "SKILL.md"
            let dir = url.deletingLastPathComponent().lastPathComponent
            var entry = Entry(title: skill ? dir : "\(dir)/\(url.lastPathComponent)", body: text, kind: skill ? .skill : .context)
            entry.id = url.path
            entry.path = url.path
            found.append(entry)
        }
        for root in workspaces.prefix(64) {
            for name in names { inspect(root.appendingPathComponent(name)) }
        }
        for root in roots.prefix(32) {
            guard root.resolvingSymlinksInPath().path == root.path,
                  let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let file as URL in walker.prefix(2048) {
                if found.count >= 256 { break }
                guard let info = try? file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      info.isSymbolicLink == false else { continue }
                if info.isDirectory == true {
                    if walker.level >= 5 { walker.skipDescendants() }
                } else {
                    inspect(file)
                }
            }
        }
        return found
    }

    public struct Injection: Sendable {
        public var entries: [Entry] = []
        public var text = ""
        public var truncated = false

        public var utf8ByteCount: Int { text.utf8.count }

        public func merging(_ existing: String?, maxBytes: Int = MiniBoxContextVault.mergedByteLimit) -> String? {
            guard !text.isEmpty else {
                guard let existing else { return nil }
                return MiniBoxContextVault.truncateUTF8(existing, maxBytes: maxBytes).value
            }
            let combined = [existing, text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
            return MiniBoxContextVault.truncateUTF8(combined, maxBytes: maxBytes).value
        }
    }

    public var injection: Injection { injection(includingSkills: true) }

    public func injection(includingSkills: Bool) -> Injection {
        var result = Injection()
        for entry in entries where entry.enabled && (includingSkills || entry.kind != .skill) {
            let header = (result.text.isEmpty ? "" : "\n\n") + "[\(entry.kind.rawValue) · \(entry.title)]\n"
            let availableBytes = Self.injectionByteLimit - result.text.utf8.count - header.utf8.count
            guard availableBytes > 0 else { result.truncated = true; break }
            let clipped = Self.truncateUTF8(entry.body, maxBytes: availableBytes)
            guard !clipped.value.isEmpty else { result.truncated = true; break }
            result.entries.append(entry)
            result.text += header + clipped.value
            if clipped.truncated { result.truncated = true; break }
        }
        return result
    }
}
