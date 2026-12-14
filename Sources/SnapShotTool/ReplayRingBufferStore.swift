@preconcurrency import AVFoundation
import Darwin

actor ReplayRingBufferStore {
    static let cache = URL.cachesDirectory.appending(path: "Veto/Replay", directoryHint: .isDirectory)
    nonisolated let baseURL: URL
    nonisolated let cursor = ReplayCursorTimeline()
    private let files = FileManager.default

    // Head-indexed FIFO ring buffer maintained sorted ascending by `end` for O(1) amortized eviction.
    private var ring: [ReplaySegment?] = []
    private var ringHead = 0
    private var ringCount = 0
    private var preparedDisplays: Set<String> = []
    private var indexedKeys: Set<String> = []
    private var cachedFilteredSegments: [ReplaySegment]?
    private var minutes: Int
    private(set) var generation = 0
    private(set) var bytesOnDisk: Int64 = 0
    private(set) var indexRevision = 0

    init(baseURL: URL = cache, retentionMinutes: Int = 5) {
        self.baseURL = baseURL
        minutes = min(60, max(1, retentionMinutes))
    }

    var segmentCount: Int { ringCount }

    /// O(1) oldest segment end timestamp (used by ReplayCoordinator to schedule exact demand-driven eviction).
    var oldestSegmentEnd: Date? {
        guard ringCount > 0, ringHead < ring.count else { return nil }
        return ring[ringHead]?.end
    }

    func nextExpirationDelay(retentionMinutes: Int, now: Date = Date()) -> TimeInterval? {
        guard let oldestEnd = oldestSegmentEnd else { return nil }
        let clamped = min(60, max(1, retentionMinutes))
        let expireAt = oldestEnd.addingTimeInterval(Double(clamped * 60))
        return max(0, expireAt.timeIntervalSince(now))
    }

    func prepare(_ displayID: String) throws -> URL {
        let folder = baseURL.appendingPathComponent(displayID, isDirectory: true)
        if preparedDisplays.contains(displayID) {
            return folder
        }
        for url in [baseURL, folder] {
            try files.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Self.chmodFast(url, mode: 0o700)
        }
        preparedDisplays.insert(displayID)
        return folder
    }

    /// A live segment closes within one rotation (<= 30 s). A partial older than this belongs to no
    /// writer. It was written without movie fragments, so its index only lands at finish: discard it.
    static let orphanPartialAge: TimeInterval = 120

    /// Reconciles the index with the files on disk. The atomic filename carries the complete index
    /// record. Idempotent: run at launch and again during maintenance. One unreadable folder or a
    /// file that disappears mid-scan skips that entry; it never fails the whole Replay.
    func restore(now: Date = Date()) async throws {
        let epoch = generation
        dropSegmentsMissingOnDisk()
        guard files.fileExists(atPath: baseURL.path) else { return }
        for folder in try files.contentsOfDirectory(at: baseURL, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            guard let flags = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  flags.isDirectory == true, flags.isSymbolicLink != true,
                  let entries = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
            else { continue }
            let displayID = folder.lastPathComponent
            for url in entries where url.pathExtension == "mov" {
                let key = Self.indexKey(displayID: displayID, url: url)
                guard !indexedKeys.contains(key) else { continue }
                if url.lastPathComponent.hasSuffix(".partial.mov") {
                    // Another MiniBox process (a reinstall overlap) may still be writing it.
                    let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                    if now.timeIntervalSince(modified ?? .distantPast) >= Self.orphanPartialAge { try? Self.unlinkFast(url) }
                    continue
                }
                let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_")
                let hasVideo = await Self.hasVideoTrack(at: url)
                guard epoch == generation else { return }
                guard !indexedKeys.contains(key) else { continue }
                let identifier = parts.first.map { $0.hasPrefix("filtered-") ? $0.dropFirst("filtered-".count) : $0 }
                guard hasVideo, parts.count == 3, let identifier, let id = UUID(uuidString: String(identifier)),
                      let start = Double(parts[1]), let end = Double(parts[2]), start.isFinite, end.isFinite, end >= start,
                      let size = Self.fileSizeFast(url) else {
                    try? Self.unlinkFast(url)
                    continue
                }
                guard (try? Self.chmodFast(url, mode: 0o600)) != nil else { continue }
                insert(.init(id: id, displayID: displayID, url: url,
                             start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end), bytes: size))
            }
        }
        try evict(retentionMinutes: minutes, now: now)
    }

    /// Removes index entries whose movie left the disk, so no reader is handed a missing file.
    private func dropSegmentsMissingOnDisk() {
        guard ringCount > 0 else { return }
        var kept: [ReplaySegment?] = []
        kept.reserveCapacity(ringCount)
        var dropped = false
        for idx in ringHead..<ring.count {
            guard let segment = ring[idx] else { continue }
            if Self.fileSizeFast(segment.url) == nil {
                ReplayKeyframeIndex.shared.remove(url: segment.url)
                indexedKeys.remove(Self.indexKey(displayID: segment.displayID, url: segment.url))
                bytesOnDisk -= segment.bytes
                dropped = true
            } else {
                kept.append(segment)
            }
        }
        guard dropped else { return }
        ring = kept
        ringHead = 0
        ringCount = kept.count
        indexRevision += 1
        cachedFilteredSegments = nil
    }

    private static func indexKey(displayID: String, url: URL) -> String {
        "\(displayID)/\(url.lastPathComponent)"
    }

    private nonisolated static func hasVideoTrack(at url: URL) async -> Bool {
        let tracks = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        return tracks?.isEmpty == false
    }

    /// O(1) append on monotonic `end` timestamps (steady-state recording); binary-search insertion if out of order.
    private func insert(_ segment: ReplaySegment) {
        indexedKeys.insert(Self.indexKey(displayID: segment.displayID, url: segment.url))
        indexRevision += 1
        bytesOnDisk += segment.bytes
        cachedFilteredSegments = nil

        if ringCount == 0 {
            ring.removeAll(keepingCapacity: true)
            ringHead = 0
            ring.append(segment)
            ringCount = 1
            return
        }

        if let tail = ring.last ?? nil, segment.end >= tail.end {
            ring.append(segment)
            ringCount += 1
            return
        }

        // Out-of-order insertion (e.g., restore across multiple displays): binary search in ring[ringHead..<ring.count].
        var lo = ringHead
        var hi = ring.count
        while lo < hi {
            let mid = lo + ((hi - lo) >> 1)
            if let item = ring[mid], item.end <= segment.end {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        ring.insert(segment, at: lo)
        ringCount += 1
    }

    func snapshot(after revision: Int) -> (revision: Int, segments: [ReplaySegment], bytes: Int64)? {
        guard revision != indexRevision else { return nil }
        return (indexRevision, segments(), bytesOnDisk)
    }

    // Earlier recordings used a mutable exclusion list. Age them out normally, but never preview them.
    func segments() -> [ReplaySegment] {
        if let cached = cachedFilteredSegments {
            return cached
        }
        var result: [ReplaySegment] = []
        result.reserveCapacity(ringCount)
        if ringCount > 0 {
            for idx in ringHead..<ring.count {
                if let seg = ring[idx], seg.url.lastPathComponent.hasPrefix("filtered-") {
                    result.append(seg)
                }
            }
            result.sort { $0.start < $1.start }
        }
        cachedFilteredSegments = result
        return result
    }

    func publish(tempURL: URL, displayID: String, start: Date, end: Date, generation: Int,
                 keyframes: [ReplayIndexedKeyframe] = [],
                 telemetry: ReplayPipelineTelemetry? = nil) throws {
        let cpuStart = telemetry != nil ? ReplayPipelineTelemetry.threadCpuNowNs() : 0
        defer {
            if let telemetry {
                telemetry.recordWrite(cpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- cpuStart)
            }
        }
        guard generation == self.generation else {
            try? Self.unlinkFast(tempURL)
            return
        }
        // Another process or a wipe can unlink the movie before it closes. Drop this one segment.
        guard let size = Self.fileSizeFast(tempURL) else { return }
        let id = UUID()
        let folder = try prepare(displayID)
        let url = folder.appendingPathComponent("filtered-\(id)_\(start.timeIntervalSince1970)_\(end.timeIntervalSince1970).mov")
        try Self.chmodFast(tempURL, mode: 0o600)
        try Self.renameFast(from: tempURL, to: url, fallback: files)
        if !keyframes.isEmpty {
            ReplayKeyframeIndex.shared.store(keyframes: keyframes, for: url)
        }
        insert(.init(id: id, displayID: displayID, url: url, start: start, end: end, bytes: size))
        try evict(retentionMinutes: minutes)
    }

    /// O(1) amortized eviction from the head of the end-sorted ring buffer.
    func evict(retentionMinutes: Int, now: Date = Date()) throws {
        minutes = min(60, max(1, retentionMinutes))
        guard ringCount > 0 else { return }
        let cutoff = now.addingTimeInterval(-Double(minutes * 60))
        var evictedAny = false

        while ringHead < ring.count, let oldest = ring[ringHead], oldest.end <= cutoff {
            ReplayKeyframeIndex.shared.remove(url: oldest.url)
            try Self.unlinkFast(oldest.url)
            indexedKeys.remove(Self.indexKey(displayID: oldest.displayID, url: oldest.url))
            ring[ringHead] = nil
            ringHead += 1
            ringCount -= 1
            bytesOnDisk -= oldest.bytes
            indexRevision += 1
            evictedAny = true
        }

        if evictedAny {
            cachedFilteredSegments = nil
            if ringCount == 0 {
                ring.removeAll(keepingCapacity: true)
                ringHead = 0
            } else if ringHead >= 64 && ringHead * 2 >= ring.count {
                ring.removeFirst(ringHead)
                ringHead = 0
            }
        }
    }

    func clear() throws {
        generation += 1
        preparedDisplays.removeAll()
        ReplayKeyframeIndex.shared.removeAll(under: baseURL)
        if files.fileExists(atPath: baseURL.path) { try files.removeItem(at: baseURL) }
        indexRevision += 1
        ring.removeAll()
        indexedKeys.removeAll()
        ringHead = 0
        ringCount = 0
        cachedFilteredSegments = nil
        bytesOnDisk = 0
    }

    // MARK: - Zero-Allocation POSIX Filesystem Helpers

    private nonisolated static func chmodFast(_ url: URL, mode: mode_t) throws {
        let rc = url.withUnsafeFileSystemRepresentation { ptr -> Int32 in
            guard let ptr else { return -1 }
            return Darwin.chmod(ptr, mode)
        }
        if rc != 0 {
            try FileManager.default.setAttributes([.posixPermissions: Int(mode)], ofItemAtPath: url.path)
        }
    }

    private nonisolated static func fileSizeFast(_ url: URL) -> Int64? {
        url.withUnsafeFileSystemRepresentation { ptr -> Int64? in
            guard let ptr else { return nil }
            var st = stat()
            guard lstat(ptr, &st) == 0 else { return nil }
            return Int64(st.st_size)
        }
    }

    private nonisolated static func renameFast(from src: URL, to dst: URL, fallback: FileManager) throws {
        let rc = src.withUnsafeFileSystemRepresentation { sPtr in
            dst.withUnsafeFileSystemRepresentation { dPtr -> Int32 in
                guard let sPtr, let dPtr else { return -1 }
                return Darwin.rename(sPtr, dPtr)
            }
        }
        if rc != 0 {
            try fallback.moveItem(at: src, to: dst)
        }
    }

    private nonisolated static func unlinkFast(_ url: URL) throws {
        let rc = url.withUnsafeFileSystemRepresentation { ptr -> Int32 in
            guard let ptr else { return -1 }
            return Darwin.unlink(ptr)
        }
        if rc != 0 && errno != ENOENT {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }
}
