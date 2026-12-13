import AppKit
import CryptoKit
import Foundation
import Observation

// MARK: - Semantic Version

public struct SemanticVersion: Comparable, Equatable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
        let trimmed = prerelease?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.prerelease = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    public init?(parsing raw: String) {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("v") || cleaned.hasPrefix("V") {
            cleaned.removeFirst()
        }
        guard !cleaned.isEmpty else { return nil }

        // Strip optional +build metadata
        if let plusIdx = cleaned.firstIndex(of: "+") {
            cleaned = String(cleaned[..<plusIdx])
        }

        let corePart: String
        let prePart: String?
        if let dashIdx = cleaned.firstIndex(of: "-") {
            corePart = String(cleaned[..<dashIdx])
            let suffix = String(cleaned[cleaned.index(after: dashIdx)...])
            prePart = suffix.isEmpty ? nil : suffix
        } else {
            corePart = cleaned
            prePart = nil
        }

        let components = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard !components.isEmpty, components.count <= 3 else { return nil }
        var nums: [Int] = []
        for component in components {
            guard let value = Int(component), value >= 0 else { return nil }
            nums.append(value)
        }

        self.major = nums[0]
        self.minor = nums.count > 1 ? nums[1] : 0
        self.patch = nums.count > 2 ? nums[2] : 0
        self.prerelease = prePart
    }

    public var description: String {
        let base = "\(major).\(minor).\(patch)"
        if let prerelease {
            return "\(base)-\(prerelease)"
        }
        return base
    }

    public var displayTag: String {
        "v\(description)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (nil, .some):
            return false // Stable release is newer than prerelease of same version
        case (.some, nil):
            return true
        case let (.some(lPre), .some(rPre)):
            let lParts = lPre.split(separator: ".")
            let rParts = rPre.split(separator: ".")
            let count = max(lParts.count, rParts.count)
            for idx in 0..<count {
                if idx >= lParts.count { return true }
                if idx >= rParts.count { return false }
                let lp = String(lParts[idx])
                let rp = String(rParts[idx])
                if lp == rp { continue }
                if let ln = Int(lp), let rn = Int(rp) {
                    return ln < rn
                }
                return lp.localizedStandardCompare(rp) == .orderedAscending
            }
            return false
        }
    }
}

// MARK: - Release Metadata & State

public struct MiniBoxReleaseInfo: Codable, Equatable, Sendable {
    public let version: SemanticVersion
    public let tagName: String
    public let title: String
    public let releaseNotes: String
    public let htmlURL: URL
    public let publishedAt: Date?
    public let assetName: String?
    public let downloadURL: URL?
    public let assetSizeBytes: Int64?
    public let sha256URL: URL?
    public let sha256Digest: String?

    public init(
        version: SemanticVersion,
        tagName: String,
        title: String,
        releaseNotes: String,
        htmlURL: URL,
        publishedAt: Date? = nil,
        assetName: String? = nil,
        downloadURL: URL? = nil,
        assetSizeBytes: Int64? = nil,
        sha256URL: URL? = nil,
        sha256Digest: String? = nil
    ) {
        self.version = version
        self.tagName = tagName
        self.title = title.hasPrefix("MiniBox ") ? "Veto" + title.dropFirst("MiniBox".count) : title
        self.releaseNotes = releaseNotes
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.assetName = assetName
        self.downloadURL = downloadURL
        self.assetSizeBytes = assetSizeBytes
        self.sha256URL = sha256URL
        self.sha256Digest = sha256Digest
    }

    public var canAutoInstall: Bool {
        downloadURL != nil
    }

    public var formattedSize: String? {
        guard let bytes = assetSizeBytes, bytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Compact single-line summary extracted from the release notes for banners & toasts.
    public var shortSummary: String {
        let lines = releaseNotes
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                !line.isEmpty
                    && !line.hasPrefix("#")
                    && !line.hasPrefix("**Full Changelog**")
                    && !line.hasPrefix("<!--")
            }

        guard let first = lines.first else {
            return "New features, polish, and fixes are ready to install."
        }
        let stripped = first
            .replacingOccurrences(of: #"^[-*•]\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if stripped.count <= 110 {
            return stripped
        }
        return String(stripped.prefix(107)) + "…"
    }
}

public enum MiniBoxUpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(current: SemanticVersion, checkedAt: Date)
    case available(MiniBoxReleaseInfo)
    case downloading(release: MiniBoxReleaseInfo, progress: Double, bytesReceived: Int64, totalBytes: Int64)
    case verifying(release: MiniBoxReleaseInfo)
    case installing(release: MiniBoxReleaseInfo)
    case readyToRelaunch(release: MiniBoxReleaseInfo)
    case error(message: String)

    public var availableRelease: MiniBoxReleaseInfo? {
        switch self {
        case .available(let release),
             .downloading(let release, _, _, _),
             .verifying(let release),
             .installing(let release),
             .readyToRelaunch(let release):
            return release
        case .idle, .checking, .upToDate, .error:
            return nil
        }
    }

    public var isUpdateAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing:
            return true
        case .idle, .upToDate, .available, .readyToRelaunch, .error:
            return false
        }
    }
}

// MARK: - GitHub Release Parser

public enum GitHubReleaseParser {
    private struct WireRelease: Decodable {
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let published_at: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [WireAsset]?
    }

    private struct WireAsset: Decodable {
        let name: String
        let browser_download_url: String
        let size: Int64?
        let digest: String?
    }

    public static func parseRelease(
        data: Data,
        preferredArch: String = currentArchitecture(),
        includePrereleases: Bool = false
    ) throws -> MiniBoxReleaseInfo? {
        let decoder = JSONDecoder()
        let wire = try decoder.decode(WireRelease.self, from: data)

        if wire.draft == true { return nil }
        if wire.prerelease == true && !includePrereleases { return nil }
        guard let version = SemanticVersion(parsing: wire.tag_name) else { return nil }
        guard let htmlURL = URL(string: wire.html_url) else { return nil }

        let assets = wire.assets ?? []
        let chosenZip = pickBestZipAsset(from: assets, preferredArch: preferredArch)

        let downloadURL = chosenZip.flatMap { URL(string: $0.browser_download_url) }
        let inlineSHA = chosenZip.flatMap { extractSHA256FromDigest($0.digest) }
        let companionSHAURL = pickSHA256AssetURL(from: assets, forZipName: chosenZip?.name)

        let publishedDate: Date?
        if let rawDate = wire.published_at {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = iso.date(from: rawDate) {
                publishedDate = d
            } else {
                let fallbackISO = ISO8601DateFormatter()
                publishedDate = fallbackISO.date(from: rawDate)
            }
        } else {
            publishedDate = nil
        }

        let cleanTitle = (wire.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? "Veto \(version.displayTag)"

        return MiniBoxReleaseInfo(
            version: version,
            tagName: wire.tag_name,
            title: cleanTitle,
            releaseNotes: (wire.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            htmlURL: htmlURL,
            publishedAt: publishedDate,
            assetName: chosenZip?.name,
            downloadURL: downloadURL,
            assetSizeBytes: chosenZip?.size,
            sha256URL: companionSHAURL,
            sha256Digest: inlineSHA
        )
    }

    public static func parseSHA256Text(_ text: String, matchingFileName: String? = nil) -> String? {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let matchingFileName {
            let lowerTarget = matchingFileName.lowercased()
            for line in lines {
                if line.lowercased().contains(lowerTarget), let hex = extractFirstSHA256Hex(from: line) {
                    return hex
                }
            }
        }

        for line in lines {
            if let hex = extractFirstSHA256Hex(from: line) {
                return hex
            }
        }
        return nil
    }

    private static func pickBestZipAsset(from assets: [WireAsset], preferredArch: String) -> WireAsset? {
        let zips = assets.filter { $0.name.lowercased().hasSuffix(".zip") }
        guard !zips.isEmpty else { return nil }

        let archLower = preferredArch.lowercased()
        let scored = zips.map { asset -> (WireAsset, Int) in
            let lower = asset.name.lowercased()
            var score = 0
            if lower.contains("minibox") { score += 50 }
            if lower.contains("macos") || lower.contains("darwin") { score += 20 }
            if lower.contains(archLower) { score += 30 }
            if lower.contains("universal") { score += 25 }
            // Penalize wrong architecture explicitly
            if archLower == "arm64" && (lower.contains("x86_64") || lower.contains("intel")) { score -= 40 }
            if archLower == "x86_64" && lower.contains("arm64") { score -= 40 }
            return (asset, score)
        }

        return scored.max(by: { $0.1 < $1.1 })?.0
    }

    private static func pickSHA256AssetURL(from assets: [WireAsset], forZipName zipName: String?) -> URL? {
        if let zipName {
            let exact = "\(zipName).sha256".lowercased()
            if let match = assets.first(where: { $0.name.lowercased() == exact }) {
                return URL(string: match.browser_download_url)
            }
        }
        if let generic = assets.first(where: {
            let lower = $0.name.lowercased()
            return lower.hasSuffix(".sha256") || lower.contains("checksums")
        }) {
            return URL(string: generic.browser_download_url)
        }
        return nil
    }

    private static func extractSHA256FromDigest(_ digest: String?) -> String? {
        guard let digest else { return nil }
        let trimmed = digest.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("sha256:") {
            let candidate = String(trimmed.dropFirst("sha256:".count))
            return extractFirstSHA256Hex(from: candidate)
        }
        return extractFirstSHA256Hex(from: trimmed)
    }

    private static func extractFirstSHA256Hex(from line: String) -> String? {
        let tokens = line.split(whereSeparator: { $0.isWhitespace })
        for token in tokens {
            let s = String(token).lowercased()
            if s.count == 64 && s.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) {
                return s
            }
        }
        return nil
    }

    public static func currentArchitecture() -> String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }
}

// MARK: - Zero-Rate-Limit GitHub Releases Atom Feed Parser

public enum GitHubReleasesAtomParser {
    public static func parseFeed(
        data: Data,
        repository: String = MiniBoxUpdater.defaultRepository,
        preferredArch: String = GitHubReleaseParser.currentArchitecture(),
        includePrereleases: Bool = false
    ) -> [MiniBoxReleaseInfo] {
        let delegate = AtomFeedDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()

        let isoWithFrac = ISO8601DateFormatter()
        isoWithFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()

        var releases: [MiniBoxReleaseInfo] = []
        var seenTags: Set<String> = []

        for entry in delegate.entries {
            guard let tag = extractTagName(from: entry.linkHref, fallbackID: entry.id) else { continue }
            guard seenTags.insert(tag).inserted else { continue }
            guard let version = SemanticVersion(parsing: tag) else { continue }
            if version.prerelease != nil && !includePrereleases { continue }

            let htmlURL = URL(string: entry.linkHref)
                ?? URL(string: "https://github.com/\(repository)/releases/tag/\(tag)")!
            let assetName = "MiniBox-v\(version.description)-macos-\(preferredArch).zip"
            let downloadURL = URL(string: "https://github.com/\(repository)/releases/download/\(tag)/\(assetName)")
            let sha256URL = URL(string: "https://github.com/\(repository)/releases/download/\(tag)/\(assetName).sha256")

            let published = isoWithFrac.date(from: entry.updated) ?? isoPlain.date(from: entry.updated)
            let cleanTitle = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let notes = htmlToReadableMarkdown(entry.contentHTML)

            releases.append(
                MiniBoxReleaseInfo(
                    version: version,
                    tagName: tag,
                    title: cleanTitle.isEmpty ? "Veto \(version.displayTag)" : cleanTitle,
                    releaseNotes: notes,
                    htmlURL: htmlURL,
                    publishedAt: published,
                    assetName: assetName,
                    downloadURL: downloadURL,
                    assetSizeBytes: nil,
                    sha256URL: sha256URL,
                    sha256Digest: nil
                )
            )
        }

        return releases.sorted { $0.version > $1.version }
    }

    private static func extractTagName(from linkHref: String, fallbackID: String) -> String? {
        if let range = linkHref.range(of: "/releases/tag/") {
            let tag = String(linkHref[range.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: "?").first ?? ""
            if !tag.isEmpty { return tag }
        }
        if let last = fallbackID.split(separator: "/").last {
            let candidate = String(last).trimmingCharacters(in: .whitespacesAndNewlines)
            if SemanticVersion(parsing: candidate) != nil {
                return candidate
            }
        }
        return nil
    }

    public static func htmlToReadableMarkdown(_ html: String) -> String {
        guard !html.isEmpty else { return "" }
        var text = html
        // Convert list items & block tags into clean line breaks/bullets
        text = text.replacingOccurrences(of: #"(?i)<li[^>]*>"#, with: "\n- ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)</li>"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)</(p|div|h[1-6]|ul|ol)>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)<h[1-6][^>]*>"#, with: "\n", options: .regularExpression)
        // Strip remaining HTML tags
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        // Decode common HTML entities
        let entities: [(String, String)] = [
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'"),
            ("&nbsp;", " ")
        ]
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }

        let cleanedLines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        return cleanedLines.joined(separator: "\n")
    }

    private struct RawEntry {
        var id: String = ""
        var title: String = ""
        var updated: String = ""
        var linkHref: String = ""
        var contentHTML: String = ""
    }

    private final class AtomFeedDelegate: NSObject, XMLParserDelegate {
        var entries: [RawEntry] = []
        private var currentEntry: RawEntry?
        private var currentElement: String = ""
        private var buffer: String = ""

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            currentElement = elementName.lowercased()
            buffer = ""
            if currentElement == "entry" {
                currentEntry = RawEntry()
            } else if currentElement == "link", currentEntry != nil {
                if let href = attributeDict["href"], !href.isEmpty {
                    currentEntry?.linkHref = href
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if currentEntry != nil {
                buffer.append(string)
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let name = elementName.lowercased()
            if name == "entry", let entry = currentEntry {
                entries.append(entry)
                currentEntry = nil
            } else if currentEntry != nil {
                let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                switch name {
                case "id": currentEntry?.id = text
                case "title": currentEntry?.title = text
                case "updated": currentEntry?.updated = text
                case "content": currentEntry?.contentHTML = text
                default: break
                }
            }
            buffer = ""
            currentElement = ""
        }
    }
}

// MARK: - Updater Preferences Keys

public enum MiniBoxUpdaterDefaultsKey {
    public static let autoCheckEnabled = "minibox.updater.autoCheckEnabled"
    public static let autoInstallEnabled = "minibox.updater.autoInstallEnabled"
    public static let skippedVersion = "minibox.updater.skippedVersion"
    public static let lastCheckedAt = "minibox.updater.lastCheckedAt"
}

// MARK: - Updater Errors

public enum MiniBoxUpdaterError: Error, LocalizedError, Sendable {
    case invalidEndpoint
    case httpError(Int)
    case noDownloadableAsset
    case checksumMismatch(expected: String, actual: String)
    case extractionFailed(String)
    case invalidAppBundle(String)
    case swapLaunchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Invalid update endpoint URL."
        case .httpError(let code):
            return "GitHub returned HTTP \(code) while checking for updates."
        case .noDownloadableAsset:
            return "This release does not include a downloadable macOS .zip archive yet."
        case .checksumMismatch:
            return "Update integrity check failed (SHA-256 mismatch). Aborting install for safety."
        case .extractionFailed(let detail):
            return "Failed to unpack update archive: \(detail)"
        case .invalidAppBundle(let detail):
            return "Downloaded update bundle is invalid: \(detail)"
        case .swapLaunchFailed(let detail):
            return "Could not launch update installer: \(detail)"
        }
    }
}

// MARK: - MiniBoxUpdater

@MainActor
@Observable
public final class MiniBoxUpdater {
    public static let shared = MiniBoxUpdater()

    public nonisolated static let defaultRepository = "tyagow/minibox"
    public nonisolated static let defaultReleasesEndpoint = URL(string: "https://api.github.com/repos/tyagow/minibox/releases/latest")!
    public nonisolated static let defaultReleasesAtomFeed = URL(string: "https://github.com/tyagow/minibox/releases.atom")!
    public nonisolated static let defaultReleasesPageURL = URL(string: "https://github.com/tyagow/minibox/releases")!
    public nonisolated static let fallbackVersion = SemanticVersion(major: 2, minor: 1, patch: 0)
    public nonisolated static let expectedBundleIdentifier = "com.tiago.minibox"
    public nonisolated static let backgroundCheckInterval: TimeInterval = 30 * 60 // 30 minutes

    public private(set) var state: MiniBoxUpdateState = .idle {
        didSet {
            onStateDidChange?()
        }
    }

    /// Recent releases loaded from GitHub's zero-rate-limit Atom feed for the in-app Changelog viewer.
    public private(set) var releaseHistory: [MiniBoxReleaseInfo] = []
    public private(set) var isLoadingChangelog: Bool = false
    public private(set) var changelogError: String?

    public var autoCheckEnabled: Bool {
        didSet {
            defaults.set(autoCheckEnabled, forKey: MiniBoxUpdaterDefaultsKey.autoCheckEnabled)
            if autoCheckEnabled {
                scheduleBackgroundLoopIfNeeded()
            } else {
                backgroundTask?.cancel()
                backgroundTask = nil
            }
        }
    }

    public var autoInstallEnabled: Bool {
        didSet {
            defaults.set(autoInstallEnabled, forKey: MiniBoxUpdaterDefaultsKey.autoInstallEnabled)
        }
    }

    public var skippedVersion: String? {
        didSet {
            if let skippedVersion, !skippedVersion.isEmpty {
                defaults.set(skippedVersion, forKey: MiniBoxUpdaterDefaultsKey.skippedVersion)
            } else {
                defaults.removeObject(forKey: MiniBoxUpdaterDefaultsKey.skippedVersion)
            }
        }
    }

    public private(set) var lastCheckedAt: Date? {
        didSet {
            if let lastCheckedAt {
                defaults.set(lastCheckedAt.timeIntervalSince1970, forKey: MiniBoxUpdaterDefaultsKey.lastCheckedAt)
            } else {
                defaults.removeObject(forKey: MiniBoxUpdaterDefaultsKey.lastCheckedAt)
            }
        }
    }

    /// Optional observer invoked whenever `state` changes (e.g. menu bar badge refresh).
    public var onStateDidChange: (@MainActor () -> Void)?

    public let currentVersion: SemanticVersion
    public let releasesEndpoint: URL
    public let releasesAtomFeedURL: URL

    private let defaults: UserDefaults
    private var backgroundTask: Task<Void, Never>?
    private var activeUpdateTask: Task<Void, Never>?
    private var notifiedTagInSession: String?
    private var bannerDismissedTag: String?

    public init(
        defaults: UserDefaults = .standard,
        currentVersion: SemanticVersion? = nil,
        releasesEndpoint: URL = MiniBoxUpdater.defaultReleasesEndpoint,
        releasesAtomFeedURL: URL = MiniBoxUpdater.defaultReleasesAtomFeed
    ) {
        self.defaults = defaults
        self.releasesEndpoint = releasesEndpoint
        self.releasesAtomFeedURL = releasesAtomFeedURL

        defaults.register(defaults: [
            MiniBoxUpdaterDefaultsKey.autoCheckEnabled: true,
            MiniBoxUpdaterDefaultsKey.autoInstallEnabled: false
        ])

        self.autoCheckEnabled = defaults.bool(forKey: MiniBoxUpdaterDefaultsKey.autoCheckEnabled)
        self.autoInstallEnabled = defaults.bool(forKey: MiniBoxUpdaterDefaultsKey.autoInstallEnabled)
        self.skippedVersion = defaults.string(forKey: MiniBoxUpdaterDefaultsKey.skippedVersion)

        let lastTs = defaults.double(forKey: MiniBoxUpdaterDefaultsKey.lastCheckedAt)
        self.lastCheckedAt = lastTs > 0 ? Date(timeIntervalSince1970: lastTs) : nil

        if let explicit = currentVersion {
            self.currentVersion = explicit
        } else if let plistVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                  let parsed = SemanticVersion(parsing: plistVersion) {
            self.currentVersion = parsed
        } else {
            self.currentVersion = MiniBoxUpdater.fallbackVersion
        }
    }

    /// Whether the Hub / UI banner should currently be visible.
    public var shouldShowBanner: Bool {
        switch state {
        case .available(let release):
            return bannerDismissedTag != release.tagName
        case .downloading, .verifying, .installing, .readyToRelaunch:
            return true
        case .idle, .checking, .upToDate, .error:
            return false
        }
    }

    public func dismissBannerForCurrentSession() {
        if let release = state.availableRelease {
            bannerDismissedTag = release.tagName
            onStateDidChange?()
        }
    }

    // MARK: - Background Scheduler

    public func startBackgroundChecks(initialDelaySeconds: UInt64 = 5) {
        guard autoCheckEnabled else { return }
        scheduleBackgroundLoopIfNeeded(initialDelaySeconds: initialDelaySeconds)
    }

    private func scheduleBackgroundLoopIfNeeded(initialDelaySeconds: UInt64 = 5) {
        backgroundTask?.cancel()
        backgroundTask = Task { [weak self] in
            if initialDelaySeconds > 0 {
                try? await Task.sleep(nanoseconds: initialDelaySeconds * 1_000_000_000)
            }
            while !Task.isCancelled {
                guard let self else { return }
                if self.autoCheckEnabled && !self.state.isBusy {
                    await self.checkForUpdates(userInitiated: false)
                }
                try? await Task.sleep(nanoseconds: UInt64(Self.backgroundCheckInterval) * 1_000_000_000)
            }
        }
    }

    // MARK: - Changelog & Check for Updates

    /// Loads the full release changelog from GitHub's zero-rate-limit Atom feed.
    public func loadChangelog(force: Bool = false) async {
        if !force && !releaseHistory.isEmpty { return }
        guard !isLoadingChangelog else { return }

        isLoadingChangelog = true
        changelogError = nil
        defer { isLoadingChangelog = false }

        do {
            let releases = try await fetchReleasesFromAtomFeed()
            if !releases.isEmpty {
                releaseHistory = releases
            } else {
                changelogError = "No published releases found yet."
            }
        } catch {
            changelogError = error.localizedDescription
        }
    }

    public func checkForUpdates(userInitiated: Bool) async {
        guard !state.isBusy else { return }
        state = .checking

        do {
            // 1. Primary path: GitHub Releases Atom feed (zero API rate limit, includes full changelog history!)
            let atomReleases = (try? await fetchReleasesFromAtomFeed()) ?? []
            if !atomReleases.isEmpty {
                releaseHistory = atomReleases
            }

            // 2. Enrich with GitHub REST API when available (for exact asset byte size & custom digests);
            //    gracefully fall back to the zero-rate-limit Atom release if API is rate-limited (HTTP 403/429).
            var resolvedRelease: MiniBoxReleaseInfo? = atomReleases.first
            if let apiRelease = try await fetchLatestFromGitHubAPI(fallbackAvailable: resolvedRelease != nil) {
                resolvedRelease = apiRelease
                // Merge richer API release notes into history entry if present
                if let idx = releaseHistory.firstIndex(where: { $0.version == apiRelease.version }) {
                    releaseHistory[idx] = apiRelease
                } else {
                    releaseHistory.insert(apiRelease, at: 0)
                }
            }

            let now = Date()
            lastCheckedAt = now

            guard let release = resolvedRelease else {
                state = .upToDate(current: currentVersion, checkedAt: now)
                if userInitiated {
                    ToastHUD.shared.show(
                        title: "Veto \(currentVersion.displayTag) está atualizado",
                        subtitle: "Nenhuma versão mais recente no GitHub",
                        symbolName: "checkmark.circle.fill",
                        accent: MiniBoxTheme.signalGreen
                    )
                }
                return
            }

            if release.version > currentVersion {
                if !userInitiated && skippedVersion == release.version.description {
                    state = .upToDate(current: currentVersion, checkedAt: now)
                    return
                }

                if userInitiated {
                    bannerDismissedTag = nil
                }
                state = .available(release)

                if notifiedTagInSession != release.tagName || userInitiated {
                    notifiedTagInSession = release.tagName
                    ToastHUD.shared.show(
                        title: "Veto \(release.version.displayTag) disponível",
                        subtitle: release.shortSummary,
                        symbolName: "arrow.down.circle.fill",
                        accent: MiniBoxTheme.signalGreen,
                        duration: 4.5
                    )
                }

                if !userInitiated && autoInstallEnabled && release.canAutoInstall && Self.isRunningFromAppBundle() {
                    downloadAndInstallUpdate()
                }
            } else {
                state = .upToDate(current: currentVersion, checkedAt: now)
                if userInitiated {
                    ToastHUD.shared.show(
                        title: "Veto \(currentVersion.displayTag) está atualizado",
                        subtitle: "Versão mais recente: \(release.version.displayTag)",
                        symbolName: "checkmark.circle.fill",
                        accent: MiniBoxTheme.signalGreen
                    )
                }
            }
        } catch {
            if userInitiated {
                let message = error.localizedDescription
                state = .error(message: message)
                ToastHUD.shared.show(
                    title: "Update Check Failed",
                    subtitle: message,
                    symbolName: "exclamationmark.triangle.fill",
                    accent: MiniBoxTheme.signalAmber,
                    duration: 4.0
                )
            } else {
                if case .checking = state {
                    state = .idle
                }
            }
        }
    }

    private func fetchReleasesFromAtomFeed() async throws -> [MiniBoxReleaseInfo] {
        var request = URLRequest(url: releasesAtomFeedURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 12)
        request.setValue("application/atom+xml, application/xml, text/xml", forHTTPHeaderField: "Accept")
        request.setValue("MiniBox/\(currentVersion.description) (macOS)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MiniBoxUpdaterError.invalidEndpoint
        }
        if http.statusCode == 404 {
            return []
        }
        guard (200..<300).contains(http.statusCode) else {
            throw MiniBoxUpdaterError.httpError(http.statusCode)
        }
        return GitHubReleasesAtomParser.parseFeed(data: data)
    }

    private func fetchLatestFromGitHubAPI(fallbackAvailable: Bool) async throws -> MiniBoxReleaseInfo? {
        var request = URLRequest(url: releasesEndpoint, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MiniBox/\(currentVersion.description) (macOS)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                if fallbackAvailable { return nil }
                throw MiniBoxUpdaterError.invalidEndpoint
            }
            if http.statusCode == 404 {
                return nil
            }
            guard (200..<300).contains(http.statusCode) else {
                // Gracefully ignore 403/429 rate limits when Atom feed already succeeded
                if fallbackAvailable { return nil }
                throw MiniBoxUpdaterError.httpError(http.statusCode)
            }
            return try GitHubReleaseParser.parseRelease(data: data)
        } catch {
            if fallbackAvailable { return nil }
            throw error
        }
    }

    // MARK: - Download, Verify & Self-Update

    public func downloadAndInstallUpdate() {
        guard let release = state.availableRelease else { return }
        guard !isDownloadingOrInstalling else { return }

        guard let downloadURL = release.downloadURL else {
            openReleasePage()
            return
        }

        activeUpdateTask?.cancel()
        activeUpdateTask = Task { [weak self] in
            guard let self else { return }
            await self.performDownloadAndInstall(release: release, downloadURL: downloadURL)
        }
    }

    public func cancelUpdate() {
        activeUpdateTask?.cancel()
        activeUpdateTask = nil
        if let release = state.availableRelease {
            state = .available(release)
        }
    }

    public func skipAvailableVersion() {
        guard let release = state.availableRelease else { return }
        skippedVersion = release.version.description
        bannerDismissedTag = release.tagName
        state = .upToDate(current: currentVersion, checkedAt: Date())
    }

    public func openReleasePage() {
        let url = state.availableRelease?.htmlURL ?? Self.defaultReleasesPageURL
        NSWorkspace.shared.open(url)
    }

    private var isDownloadingOrInstalling: Bool {
        switch state {
        case .downloading, .verifying, .installing, .readyToRelaunch:
            return true
        default:
            return false
        }
    }

    private func performDownloadAndInstall(release: MiniBoxReleaseInfo, downloadURL: URL) async {
        let fm = FileManager.default
        let stagingRoot = fm.temporaryDirectory
            .appendingPathComponent("minibox-update-\(UUID().uuidString)", isDirectory: true)
        let zipURL = stagingRoot.appendingPathComponent(release.assetName ?? "MiniBox-update.zip")
        let extractDir = stagingRoot.appendingPathComponent("extracted", isDirectory: true)

        do {
            try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

            state = .downloading(
                release: release,
                progress: 0,
                bytesReceived: 0,
                totalBytes: release.assetSizeBytes ?? 0
            )

            try await downloadArchive(from: downloadURL, to: zipURL, release: release)

            try Task.checkCancellation()
            state = .verifying(release: release)

            // Verify SHA-256 checksum when release provides a digest or .sha256 file
            let expectedSHA = try await resolveExpectedSHA256(for: release)
            if let expectedSHA {
                let actualSHA = try await Task.detached(priority: .userInitiated) {
                    try Self.sha256Hex(of: zipURL)
                }.value
                guard actualSHA.lowercased() == expectedSHA.lowercased() else {
                    throw MiniBoxUpdaterError.checksumMismatch(expected: expectedSHA, actual: actualSHA)
                }
            }

            try Task.checkCancellation()
            state = .installing(release: release)

            // Unpack archive using ditto (preserves resource forks, symlinks, and codesign metadata)
            let stagedAppURL = try await Task.detached(priority: .userInitiated) {
                try Self.extractAndValidateApp(zipURL: zipURL, extractDir: extractDir)
            }.value

            let destinationAppURL = Self.resolveInstallDestination(
                bundleURL: Bundle.main.bundleURL,
                fileManager: fm
            )

            let currentPID = ProcessInfo.processInfo.processIdentifier
            let scriptContents = Self.buildSwapScript(
                currentPID: currentPID,
                stagedAppURL: stagedAppURL,
                destinationAppURL: destinationAppURL,
                stagingRootURL: stagingRoot,
                bundleIdentifier: Self.expectedBundleIdentifier
            )

            let scriptURL = stagingRoot.appendingPathComponent("apply-update.sh")
            try scriptContents.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            state = .readyToRelaunch(release: release)

            ToastHUD.shared.show(
                title: "Instalando Veto \(release.version.displayTag)…",
                subtitle: "O Veto vai reabrir em instantes",
                symbolName: "arrow.triangle.2.circlepath.circle.fill",
                accent: MiniBoxTheme.signalGreen,
                duration: 2.5
            )

            // Launch detached swap-and-relaunch script
            let launcher = Process()
            launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
            launcher.arguments = ["-c", "nohup /bin/sh \(Self.shellQuote(scriptURL.path)) >/dev/null 2>&1 &"]
            try launcher.run()
            launcher.waitUntilExit()

            guard launcher.terminationStatus == 0 else {
                throw MiniBoxUpdaterError.swapLaunchFailed("Helper exited with status \(launcher.terminationStatus).")
            }

            // Brief beat so the toast renders cleanly before terminating
            try? await Task.sleep(nanoseconds: 450_000_000)
            HotkeyManager.shared.unregisterAll()
            NSApp.terminate(nil)
        } catch is CancellationError {
            try? fm.removeItem(at: stagingRoot)
            state = .available(release)
        } catch {
            try? fm.removeItem(at: stagingRoot)
            let message = error.localizedDescription
            state = .error(message: message)
            ToastHUD.shared.show(
                title: "Update Failed",
                subtitle: message,
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalAmber,
                duration: 5.0
            )
        }
    }

    private func downloadArchive(from url: URL, to destination: URL, release: MiniBoxReleaseInfo) async throws {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 120)
        request.setValue("MiniBox/\(currentVersion.description) (macOS)", forHTTPHeaderField: "User-Agent")

        let (asyncBytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MiniBoxUpdaterError.invalidEndpoint
        }
        guard (200..<300).contains(http.statusCode) else {
            throw MiniBoxUpdaterError.httpError(http.statusCode)
        }

        let expectedTotal: Int64 = {
            if response.expectedContentLength > 0 {
                return response.expectedContentLength
            }
            return release.assetSizeBytes ?? 0
        }()

        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        var buffer = Data()
        buffer.reserveCapacity(65_536)
        var received: Int64 = 0
        var lastReportedAt = Date.distantPast

        for try await byte in asyncBytes {
            try Task.checkCancellation()
            buffer.append(byte)
            received += 1

            if buffer.count >= 65_536 {
                try handle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)

                let now = Date()
                if now.timeIntervalSince(lastReportedAt) >= 0.08 {
                    lastReportedAt = now
                    let progress = expectedTotal > 0
                        ? min(0.99, Double(received) / Double(expectedTotal))
                        : 0
                    state = .downloading(
                        release: release,
                        progress: progress,
                        bytesReceived: received,
                        totalBytes: expectedTotal
                    )
                }
            }
        }

        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
        }

        state = .downloading(
            release: release,
            progress: 1.0,
            bytesReceived: received,
            totalBytes: max(expectedTotal, received)
        )
    }

    private func resolveExpectedSHA256(for release: MiniBoxReleaseInfo) async throws -> String? {
        if let inline = release.sha256Digest, !inline.isEmpty {
            return inline
        }
        guard let shaURL = release.sha256URL else { return nil }
        var request = URLRequest(url: shaURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        request.setValue("MiniBox/\(currentVersion.description) (macOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return GitHubReleaseParser.parseSHA256Text(text, matchingFileName: release.assetName)
    }

    // MARK: - Pure Static Helpers (Testable)

    public nonisolated static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1_048_576)
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public nonisolated static func extractAndValidateApp(zipURL: URL, extractDir: URL) throws -> URL {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-xk", zipURL.path, extractDir.path]
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()

        guard proc.terminationStatus == 0 else {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw MiniBoxUpdaterError.extractionFailed(errText.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let fm = FileManager.default
        let appURL = try locateAppBundle(in: extractDir, fileManager: fm)

        let executableURL = appURL.appendingPathComponent("Contents/MacOS/MiniBox")
        guard fm.isExecutableFile(atPath: executableURL.path) else {
            throw MiniBoxUpdaterError.invalidAppBundle("Missing executable Contents/MacOS/MiniBox.")
        }

        let infoPlistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let bundleID = plist["CFBundleIdentifier"] as? String,
              bundleID == expectedBundleIdentifier else {
            throw MiniBoxUpdaterError.invalidAppBundle("Bundle identifier does not match \(expectedBundleIdentifier).")
        }

        return appURL
    }

    private nonisolated static func locateAppBundle(in extractDir: URL, fileManager: FileManager) throws -> URL {
        let direct = extractDir.appendingPathComponent("MiniBox.app")
        if fileManager.fileExists(atPath: direct.path) {
            return direct
        }

        let children = (try? fileManager.contentsOfDirectory(
            at: extractDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        if let topLevelApp = children.first(where: { $0.pathExtension == "app" }) {
            return topLevelApp
        }

        for dir in children {
            let nested = dir.appendingPathComponent("MiniBox.app")
            if fileManager.fileExists(atPath: nested.path) {
                return nested
            }
        }

        throw MiniBoxUpdaterError.invalidAppBundle("Archive did not contain MiniBox.app.")
    }

    public nonisolated static func isRunningFromAppBundle(bundleURL: URL = Bundle.main.bundleURL) -> Bool {
        bundleURL.pathExtension.lowercased() == "app"
    }

    public nonisolated static func resolveInstallDestination(
        bundleURL: URL,
        fileManager: FileManager = .default
    ) -> URL {
        let path = bundleURL.path
        let isTranslocated = path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/")
        if bundleURL.pathExtension.lowercased() == "app" && !isTranslocated {
            let parent = bundleURL.deletingLastPathComponent()
            if fileManager.isWritableFile(atPath: parent.path) {
                return bundleURL
            }
        }

        let systemApps = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if fileManager.isWritableFile(atPath: systemApps.path) {
            return systemApps.appendingPathComponent("MiniBox.app")
        }

        return fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
            .appendingPathComponent("MiniBox.app")
    }

    public nonisolated static func buildSwapScript(
        currentPID: Int32,
        stagedAppURL: URL,
        destinationAppURL: URL,
        stagingRootURL: URL,
        bundleIdentifier: String = MiniBoxUpdater.expectedBundleIdentifier
    ) -> String {
        let dest = shellQuote(destinationAppURL.path)
        let destParent = shellQuote(destinationAppURL.deletingLastPathComponent().path)
        let backup = shellQuote(destinationAppURL.path + ".minibox-backup")
        let staged = shellQuote(stagedAppURL.path)
        let stagingRoot = shellQuote(stagingRootURL.path)
        let bundleID = shellQuote(bundleIdentifier)

        return """
        #!/bin/sh
        set -eu

        PID=\(currentPID)
        DEST=\(dest)
        DEST_PARENT=\(destParent)
        BACKUP=\(backup)
        STAGED=\(staged)
        STAGING_ROOT=\(stagingRoot)
        BUNDLE_ID=\(bundleID)

        # Wait up to 20s for the running MiniBox instance to terminate cleanly
        WAITED=0
        while kill -0 "$PID" 2>/dev/null; do
          sleep 0.2
          WAITED=$((WAITED + 1))
          if [ "$WAITED" -ge 100 ]; then
            break
          fi
        done

        mkdir -p "$DEST_PARENT"

        # Clear quarantine attribute so open-source releases launch cleanly
        xattr -dr com.apple.quarantine "$STAGED" 2>/dev/null || true

        # If this Mac has the stable MiniBox Local Dev certificate, re-sign to keep TCC permissions intact
        if security find-identity -p codesigning "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null | grep -Fq '"MiniBox Local Dev"'; then
          codesign --force --deep --sign "MiniBox Local Dev" --identifier "$BUNDLE_ID" "$STAGED" >/dev/null 2>&1 || true
        fi

        rm -rf "$BACKUP"
        if [ -e "$DEST" ]; then
          mv "$DEST" "$BACKUP"
        fi

        if mv "$STAGED" "$DEST"; then
          rm -rf "$BACKUP"
        else
          if [ -e "$BACKUP" ]; then
            mv "$BACKUP" "$DEST" || true
          fi
          rm -rf "$STAGING_ROOT"
          exit 1
        fi

        rm -rf "$STAGING_ROOT"
        open -n "$DEST"
        """
    }

    public nonisolated static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
