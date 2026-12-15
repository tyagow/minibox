import Darwin
import Foundation

// MARK: - What the index keeps

/// A place on a frame, from 0 to 1, origin at the top left.
struct ReplaySearchBox: Codable, Hashable, Sendable {
    var x: Float, y: Float, width: Float, height: Float

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = Float(x); self.y = Float(y); self.width = Float(width); self.height = Float(height)
    }

    var rect: CGRect { CGRect(x: Double(x), y: Double(y), width: Double(width), height: Double(height)) }
}

/// The color of the words or of their background, read from the pixels. "erro vermelho" uses it.
enum ReplaySearchTint: UInt8, Codable, Sendable {
    case none, red, green, yellow, blue
}

/// One line of text that was on a screen, from the frame where it appeared to the last frame that still showed it.
struct ReplaySearchLine: Codable, Sendable, Equatable {
    /// Already masked: a secret never reaches this field.
    var text: String
    var box: ReplaySearchBox
    var tint: ReplaySearchTint
    var hasPrice: Bool
    var first: Date
    var last: Date
    /// The movie of the first sighting, and every movie that showed the line. Eviction reads these.
    var firstSegment: UUID
    var segments: [UUID]
}

/// What was on one screen while the same window stayed in front.
struct ReplaySearchMoment: Codable, Sendable, Identifiable, Equatable {
    struct Thumbnail: Codable, Sendable, Equatable {
        let segment: UUID
        let time: Date
        let jpeg: Data
    }

    let id: UUID
    var displayID: String
    var displayName: String
    var bundleID: String
    var appName: String
    var windowTitle: String
    var start: Date
    var end: Date
    var segments: [UUID]
    var lines: [ReplaySearchLine]
    /// One small picture per movie, so a thumbnail never outlives the video it came from.
    var thumbnails: [Thumbnail]
    /// Sentence meaning of the moment, from the on-device NaturalLanguage model.
    var vector: [Float]?
    var vectorLanguage: String?
}

/// A window of MiniBox itself (Teatro, Chat…). Its pixels are never recorded; its name helps "antes do Teatro".
struct ReplaySearchMarker: Codable, Sendable, Equatable {
    let time: Date
    let displayID: String
    let label: String
}

/// One recorded movie the index knows.
struct ReplaySearchSegmentRef: Codable, Sendable, Equatable, Hashable {
    let id: UUID
    let displayID: String
    let start: Date
    let end: Date
}

struct ReplaySearchFile: Codable, Sendable {
    static let version = 1
    var version = Self.version
    var moments: [ReplaySearchMoment] = []
    var segments: [ReplaySearchSegmentRef] = []
    var markers: [ReplaySearchMarker] = []
}

// MARK: - Library

/// The searchable index of what Replay recorded. Lives next to the movies (`ReplaySearch/index.plist`, mode 0600)
/// and follows their retention: a movie that leaves the disk takes its words and its thumbnail with it.
actor ReplaySearchLibrary {
    static let folderName = "ReplaySearch"
    nonisolated let folder: URL
    nonisolated var fileURL: URL { folder.appendingPathComponent("index.plist", isDirectory: false) }

    private var file = ReplaySearchFile()
    private(set) var corpus = ReplaySearchCorpus()
    private var dirty = false
    private var saveTask: Task<Void, Never>?
    /// Raised on every change, so the panel knows its results may be stale.
    private(set) var revision = 0

    init(root: URL) {
        folder = root.appendingPathComponent(Self.folderName, isDirectory: true)
    }

    // MARK: Reading

    var moments: [ReplaySearchMoment] { file.moments }
    var markers: [ReplaySearchMarker] { file.markers }
    var indexedSegments: Set<UUID> { Set(file.segments.map(\.id)) }
    var lineCount: Int { file.moments.reduce(0) { $0 + $1.lines.count } }

    func search(_ query: String, now: Date = Date(), live: Set<UUID>? = nil, semantic: ReplaySemanticModel? = nil,
                limit: Int = 40) -> ReplaySearchOutcome {
        ReplaySearchEngine.search(query, corpus: corpus, markers: file.markers, now: now, live: live, semantic: semantic, limit: limit)
    }

    // MARK: Writing

    /// Replaces or adds moments the indexer built for one movie, and records the movie as done.
    func commit(_ moments: [ReplaySearchMoment], segment: ReplaySearchSegmentRef, markers: [ReplaySearchMarker] = []) {
        for moment in moments {
            if let index = file.moments.firstIndex(where: { $0.id == moment.id }) {
                file.moments[index] = moment
            } else {
                file.moments.append(moment)
            }
        }
        if !file.segments.contains(segment) { file.segments.append(segment) }
        file.markers.append(contentsOf: markers)
        rebuild()
    }

    /// Drops every word, thumbnail and marker that belongs to a movie no longer on disk. Safe to run twice.
    func retain(live: Set<UUID>) {
        let gone = Set(file.segments.map(\.id)).subtracting(live)
        guard !gone.isEmpty else { return }
        remove(segments: gone)
    }

    func remove(segments gone: Set<UUID>) {
        guard !gone.isEmpty else { return }
        let goneRefs = file.segments.filter { gone.contains($0.id) }
        file.segments.removeAll { gone.contains($0.id) }
        let spans = Dictionary(file.segments.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var kept: [ReplaySearchMoment] = []
        for var moment in file.moments {
            moment.segments.removeAll { gone.contains($0) }
            moment.thumbnails.removeAll { gone.contains($0.segment) }
            let linesBefore = moment.lines.count
            var lines: [ReplaySearchLine] = []
            for var line in moment.lines {
                line.segments.removeAll { gone.contains($0) }
                guard !line.segments.isEmpty else { continue }
                if gone.contains(line.firstSegment) {
                    // The frame where it appeared is gone. Point at the first frame still on disk that showed it.
                    let next = line.segments.compactMap { spans[$0] }.min { $0.start < $1.start }
                    guard let next else { continue }
                    line.firstSegment = next.id
                    line.first = max(line.first, next.start)
                }
                lines.append(line)
            }
            moment.lines = lines
            guard !moment.segments.isEmpty else { continue }
            // The meaning was read from words that are gone: read it again from what is left.
            if lines.count != linesBefore { moment.vector = nil; moment.vectorLanguage = nil }
            let remaining = moment.segments.compactMap { spans[$0] }
            if let earliest = remaining.map(\.start).min() { moment.start = max(moment.start, earliest) }
            kept.append(moment)
        }
        file.moments = kept
        // Markers carry only a name, but they still say when something happened: they age out with the oldest movie.
        if let oldest = file.segments.map(\.start).min() {
            file.markers.removeAll { $0.time < oldest }
        } else if !goneRefs.isEmpty {
            file.markers.removeAll()
        }
        rebuild()
    }

    /// Forgets everything and deletes the file. Used when the switch goes off and when Replay wipes.
    func wipe() {
        saveTask?.cancel()
        saveTask = nil
        file = ReplaySearchFile()
        dirty = false
        try? FileManager.default.removeItem(at: folder)
        rebuild(save: false)
    }

    private func rebuild(save: Bool = true) {
        corpus = ReplaySearchCorpus(moments: file.moments)
        revision += 1
        guard save else { return }
        dirty = true
        scheduleSave()
    }

    // MARK: Disk

    private func scheduleSave() {
        guard saveTask == nil else { return }
        saveTask = Task(priority: .background) { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            await self?.flush()
        }
    }

    /// Writes the index now. Atomic write, then 0600: only this user can read it.
    func flush() {
        saveTask = nil
        guard dirty else { return }
        dirty = false
        do {
            try Self.prepare(folder)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let data = try encoder.encode(file)
            let temp = folder.appendingPathComponent(".index-\(UUID().uuidString).tmp", isDirectory: false)
            guard FileManager.default.createFile(atPath: temp.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return }
            let handle = try FileHandle(forWritingTo: temp)
            try handle.write(contentsOf: data)
            try handle.close()
            if rename(temp.path, fileURL.path) != 0 { try? FileManager.default.removeItem(at: temp) }
            chmod(fileURL.path, 0o600)
        } catch {
            dirty = true
        }
    }

    /// Reads the index left by an earlier launch. A file from another version or a broken one is deleted.
    func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        guard let stored = try? PropertyListDecoder().decode(ReplaySearchFile.self, from: data),
              stored.version == ReplaySearchFile.version else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        chmod(fileURL.path, 0o600)
        file = stored
        rebuild(save: false)
    }

    private static func prepare(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(folder.path, 0o700)
    }
}

// MARK: - Corpus

/// The index shaped for fast queries: every word gets a number once, every line keeps the numbers of its words.
struct ReplaySearchCorpus: Sendable {
    struct LineInfo: Sendable {
        let tint: ReplaySearchTint
        let hasPrice: Bool
        let first: Date
    }

    struct Entry: Sendable {
        let moment: ReplaySearchMoment
        let lineWords: [[Int32]]
        let lineInfo: [LineInfo]
        let titleWords: [Int32]
        let appWords: [Int32]
        /// Folded words of the window title, for app families named by title ("Google Sheets").
        let titleSet: Set<String>
    }

    private(set) var entries: [Entry] = []
    private(set) var vocabulary: [String] = []
    private(set) var bytes: [[UInt8]] = []
    private(set) var ids: [String: Int32] = [:]
    /// In how many lines each word appears: rare words weigh more.
    private(set) var frequency: [Int32] = []

    init() {}

    init(moments: [ReplaySearchMoment]) {
        entries.reserveCapacity(moments.count)
        for moment in moments {
            var lineWords: [[Int32]] = []
            lineWords.reserveCapacity(moment.lines.count)
            for line in moment.lines {
                let words = ReplaySearchText.tokens(line.text).map { intern($0) }
                for word in Set(words) { frequency[Int(word)] += 1 }
                lineWords.append(words)
            }
            let titleTokens = ReplaySearchText.tokens(moment.windowTitle)
            let title = titleTokens.map { intern($0) }
            let app = ReplaySearchText.tokens(moment.appName).map { intern($0) }
            entries.append(Entry(moment: moment, lineWords: lineWords,
                                 lineInfo: moment.lines.map { LineInfo(tint: $0.tint, hasPrice: $0.hasPrice, first: $0.first) },
                                 titleWords: title, appWords: app, titleSet: Set(titleTokens)))
        }
    }

    private mutating func intern(_ word: String) -> Int32 {
        if let id = ids[word] { return id }
        let id = Int32(vocabulary.count)
        ids[word] = id
        vocabulary.append(word)
        bytes.append(Array(word.utf8))
        frequency.append(0)
        return id
    }

    var lineCount: Int { entries.reduce(0) { $0 + $1.lineWords.count } }
}
