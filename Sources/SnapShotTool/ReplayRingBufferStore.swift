@preconcurrency import AVFoundation

actor ReplayRingBufferStore {
    static let cache = URL.cachesDirectory.appending(path: "Veto/Replay", directoryHint: .isDirectory)
    nonisolated let baseURL: URL
    private let files = FileManager.default
    private var index: [ReplaySegment] = []
    private var minutes: Int
    private(set) var generation = 0
    private(set) var bytesOnDisk: Int64 = 0
    private(set) var indexRevision = 0

    init(baseURL: URL = cache, retentionMinutes: Int = 5) {
        self.baseURL = baseURL
        minutes = retentionMinutes
    }

    func prepare(_ displayID: String) throws -> URL {
        let folder = baseURL.appendingPathComponent(displayID, isDirectory: true)
        for url in [baseURL, folder] {
            try files.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        return folder
    }

    // Run once before opening streams. The atomic filename carries the complete index record.
    func restore() async throws {
        let epoch = generation
        guard files.fileExists(atPath: baseURL.path) else { return }
        for folder in try files.contentsOfDirectory(at: baseURL, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            let flags = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard flags.isDirectory == true, flags.isSymbolicLink != true else { continue }
            for url in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where url.pathExtension == "mov" {
                let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_")
                let hasVideo = url.lastPathComponent.hasSuffix(".partial.mov") ? false :
                    await Self.hasVideoTrack(at: url)
                guard epoch == generation else { return }
                let identifier = parts.first.map { $0.hasPrefix("filtered-") ? $0.dropFirst("filtered-".count) : $0 }
                guard hasVideo, parts.count == 3, let identifier, let id = UUID(uuidString: String(identifier)),
                      let start = Double(parts[1]), let end = Double(parts[2]), start.isFinite, end.isFinite, end >= start,
                      let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                    try files.removeItem(at: url)
                    continue
                }
                try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                insert(.init(id: id, displayID: folder.lastPathComponent, url: url,
                             start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end), bytes: Int64(size)))
            }
        }
        try evict(retentionMinutes: minutes)
    }

    private nonisolated static func hasVideoTrack(at url: URL) async -> Bool {
        let tracks = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        return tracks?.isEmpty == false
    }

    private func insert(_ segment: ReplaySegment) {
        indexRevision += 1
        index.append(segment)
        bytesOnDisk += segment.bytes
    }

    // Earlier recordings used a mutable exclusion list. Age them out normally, but never preview them.
    func segments() -> [ReplaySegment] {
        index.filter { $0.url.lastPathComponent.hasPrefix("filtered-") }.sorted { $0.start < $1.start }
    }

    func publish(tempURL: URL, displayID: String, start: Date, end: Date, generation: Int,
                 telemetry: ReplayPipelineTelemetry? = nil) throws {
        let cpuStart = telemetry != nil ? ReplayPipelineTelemetry.threadCpuNowNs() : 0
        defer {
            if let telemetry {
                telemetry.recordWrite(cpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- cpuStart)
            }
        }
        guard generation == self.generation else {
            try? files.removeItem(at: tempURL)
            return
        }
        let id = UUID()
        let url = try prepare(displayID).appendingPathComponent("filtered-\(id)_\(start.timeIntervalSince1970)_\(end.timeIntervalSince1970).mov")
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
        let size = try tempURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try files.moveItem(at: tempURL, to: url)
        insert(.init(id: id, displayID: displayID, url: url, start: start, end: end, bytes: Int64(size)))
        try evict(retentionMinutes: minutes)
    }

    func evict(retentionMinutes: Int, now: Date = Date()) throws {
        minutes = min(60, max(1, retentionMinutes))
        let cutoff = now.addingTimeInterval(-Double(minutes * 60))
        for i in index.indices.reversed() where index[i].end <= cutoff {
            if files.fileExists(atPath: index[i].url.path) { try files.removeItem(at: index[i].url) }
            indexRevision += 1
            bytesOnDisk -= index.remove(at: i).bytes
        }
    }

    func clear() throws {
        generation += 1
        if files.fileExists(atPath: baseURL.path) { try files.removeItem(at: baseURL) }
        indexRevision += 1
        index.removeAll()
        bytesOnDisk = 0
    }
}
