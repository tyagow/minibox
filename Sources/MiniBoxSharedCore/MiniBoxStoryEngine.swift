import Foundation

// MARK: - Literal Anchors

/// Deterministic anchor kinds extracted verbatim from raw event payloads before any display humanization.
public enum AnchorKind: String, Codable, Hashable, Sendable, CaseIterable {
    case cidr
    case ipAddress
    case entityID
    case incidentID
    case webACL
    case repoPR
    case commitSHA
    case threadID
    case explicitDedupeKey

    /// Only these six deterministic literal kinds are permitted to join events into a shared story.
    public var isStrongJoinKey: Bool {
        switch self {
        case .incidentID, .entityID, .cidr, .webACL, .repoPR, .explicitDedupeKey:
            return true
        case .ipAddress, .commitSHA, .threadID:
            return false
        }
    }

    /// Lower value means higher specificity when selecting a canonical story identity or resolving links.
    var identityPrecedence: Int {
        switch self {
        case .incidentID: return 0
        case .repoPR: return 1
        case .entityID: return 2
        case .cidr: return 3
        case .explicitDedupeKey: return 4
        case .webACL: return 5
        case .threadID: return 6
        case .commitSHA: return 7
        case .ipAddress: return 8
        }
    }
}

/// A deterministic verbatim anchor extracted directly from source text or metadata.
public struct MiniBoxLiteralAnchor: Codable, Equatable, Hashable, Sendable {
    public let kind: AnchorKind
    public let rawToken: String
    public let canonicalValue: String

    public var isStrongJoinKey: Bool { kind.isStrongJoinKey }

    public init(kind: AnchorKind, rawToken: String, canonicalValue: String) {
        self.kind = kind
        self.rawToken = rawToken
        self.canonicalValue = canonicalValue
    }

    var joinKey: String {
        "\(kind.rawValue):\(canonicalValue)"
    }
}

// MARK: - Event, Branch & Story Models

/// Raw event ingested into the persistent situational intelligence graph.
public struct MiniBoxStoryEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let source: String
    public let channel: String
    public let title: String
    public let body: String
    public let fullContent: String?
    public let dedupeKey: String?
    public let priority: String
    public let hasPendingDecision: Bool
    public let decisionID: String?
    public let revision: Int
    public let timestamp: Date
    public let isRead: Bool

    public init(
        id: String,
        source: String,
        channel: String,
        title: String,
        body: String,
        fullContent: String? = nil,
        dedupeKey: String? = nil,
        priority: String = "info",
        hasPendingDecision: Bool = false,
        decisionID: String? = nil,
        revision: Int = 1,
        timestamp: Date,
        isRead: Bool = false
    ) {
        self.id = id
        self.source = source
        self.channel = channel
        self.title = title
        self.body = body
        self.fullContent = fullContent
        self.dedupeKey = dedupeKey
        self.priority = priority
        self.hasPendingDecision = hasPendingDecision
        self.decisionID = decisionID
        self.revision = revision
        self.timestamp = timestamp
        self.isRead = isRead
    }
}

/// An independently actionable decision branch preserved inside a story.
public struct MiniBoxStoryBranch: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let decisionID: String
    public let eventID: String
    public let source: String
    public let title: String
    public let summary: String
    public let priority: String
    public let revision: Int
    public let timestamp: Date
    public let isPending: Bool
    public let isRead: Bool
    public let anchors: [MiniBoxLiteralAnchor]

    public init(
        id: String,
        decisionID: String,
        eventID: String,
        source: String,
        title: String,
        summary: String,
        priority: String,
        revision: Int,
        timestamp: Date,
        isPending: Bool,
        isRead: Bool,
        anchors: [MiniBoxLiteralAnchor]
    ) {
        self.id = id
        self.decisionID = decisionID
        self.eventID = eventID
        self.source = source
        self.title = title
        self.summary = summary
        self.priority = priority
        self.revision = revision
        self.timestamp = timestamp
        self.isPending = isPending
        self.isRead = isRead
        self.anchors = anchors
    }
}

/// Consolidated ongoing situation in the many-to-many story graph.
public struct MiniBoxStory: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let primaryAnchor: MiniBoxLiteralAnchor?
    public let anchors: [MiniBoxLiteralAnchor]
    public let strongAnchors: [MiniBoxLiteralAnchor]
    public let displayTitle: String
    public let sources: [String]
    public let channels: [String]
    public let events: [MiniBoxStoryEvent]
    public let substantiveEventIDs: [String]
    public let foldedEventIDs: [String]
    public let foldedNoiseCount: Int
    public let decisionBranches: [MiniBoxStoryBranch]
    public let linkedStoryIDs: [String]
    public let linkedDigestEventIDs: [String]
    public let isMultiSituationDigest: Bool
    public let highestPriority: String
    public let hasPriorityEscalation: Bool
    public let currentRevision: Int
    public let firstTimestamp: Date
    public let latestTimestamp: Date
    public let unreadCount: Int

    public var pendingDecisionCount: Int {
        decisionBranches.filter(\.isPending).count
    }

    public var hasPendingDecisions: Bool {
        pendingDecisionCount > 0
    }

    public var noiseFoldBadge: String? {
        foldedNoiseCount > 0 ? "×\(foldedNoiseCount + 1)" : nil
    }

    public init(
        id: String,
        primaryAnchor: MiniBoxLiteralAnchor?,
        anchors: [MiniBoxLiteralAnchor],
        strongAnchors: [MiniBoxLiteralAnchor],
        displayTitle: String,
        sources: [String],
        channels: [String],
        events: [MiniBoxStoryEvent],
        substantiveEventIDs: [String],
        foldedEventIDs: [String],
        foldedNoiseCount: Int,
        decisionBranches: [MiniBoxStoryBranch],
        linkedStoryIDs: [String],
        linkedDigestEventIDs: [String],
        isMultiSituationDigest: Bool,
        highestPriority: String,
        hasPriorityEscalation: Bool,
        currentRevision: Int,
        firstTimestamp: Date,
        latestTimestamp: Date,
        unreadCount: Int
    ) {
        self.id = id
        self.primaryAnchor = primaryAnchor
        self.anchors = anchors
        self.strongAnchors = strongAnchors
        self.displayTitle = displayTitle
        self.sources = sources
        self.channels = channels
        self.events = events
        self.substantiveEventIDs = substantiveEventIDs
        self.foldedEventIDs = foldedEventIDs
        self.foldedNoiseCount = foldedNoiseCount
        self.decisionBranches = decisionBranches
        self.linkedStoryIDs = linkedStoryIDs
        self.linkedDigestEventIDs = linkedDigestEventIDs
        self.isMultiSituationDigest = isMultiSituationDigest
        self.highestPriority = highestPriority
        self.hasPriorityEscalation = hasPriorityEscalation
        self.currentRevision = currentRevision
        self.firstTimestamp = firstTimestamp
        self.latestTimestamp = latestTimestamp
        self.unreadCount = unreadCount
    }
}

/// Exact delta computed against the last revision explicitly reviewed by the operator.
public struct MiniBoxStoryDiff: Codable, Equatable, Sendable {
    public let storyID: String
    public let lastSeenRevision: Int
    public let currentRevision: Int
    public let addedLines: [String]
    public let unchangedLineCount: Int
    public let totalCurrentLineCount: Int
    public let newDecisionBranches: [MiniBoxStoryBranch]
    public let newAnchors: [MiniBoxLiteralAnchor]
    public let newAnchorCount: Int
    public let priorityEscalated: Bool
    public let newFoldedNoiseCount: Int
    public let hasMaterialChange: Bool

    /// Fraction of lines the operator avoids re-reading (`0.0 ... 1.0`).
    public var lineReductionRatio: Double {
        guard totalCurrentLineCount > 0 else { return 0.0 }
        let ratio = 1.0 - (Double(addedLines.count) / Double(totalCurrentLineCount))
        return min(1.0, max(0.0, ratio))
    }

    public init(
        storyID: String,
        lastSeenRevision: Int,
        currentRevision: Int,
        addedLines: [String],
        unchangedLineCount: Int,
        totalCurrentLineCount: Int,
        newDecisionBranches: [MiniBoxStoryBranch],
        newAnchors: [MiniBoxLiteralAnchor],
        newAnchorCount: Int,
        priorityEscalated: Bool,
        newFoldedNoiseCount: Int,
        hasMaterialChange: Bool
    ) {
        self.storyID = storyID
        self.lastSeenRevision = lastSeenRevision
        self.currentRevision = currentRevision
        self.addedLines = addedLines
        self.unchangedLineCount = unchangedLineCount
        self.totalCurrentLineCount = totalCurrentLineCount
        self.newDecisionBranches = newDecisionBranches
        self.newAnchors = newAnchors
        self.newAnchorCount = newAnchorCount
        self.priorityEscalated = priorityEscalated
        self.newFoldedNoiseCount = newFoldedNoiseCount
        self.hasMaterialChange = hasMaterialChange
    }
}

// MARK: - Benchmark Models

/// Ground-truth labeled corpus event for automated `MiniBoxBench` verification.
public struct MiniBoxBenchLabeledEvent: Codable, Equatable, Sendable {
    public let event: MiniBoxStoryEvent
    public let groundTruthSituationID: String

    public init(event: MiniBoxStoryEvent, groundTruthSituationID: String) {
        self.event = event
        self.groundTruthSituationID = groundTruthSituationID
    }
}

/// Falsifiable benchmark report for `MiniBoxBench` corpus gates.
public struct MiniBoxStoryBenchReport: Codable, Equatable, Sendable {
    public let rawEventCount: Int
    public let storyRowCount: Int
    public let rowReductionRatio: Double
    public let falseMergeCount: Int
    public let pendingDecisionInputCount: Int
    public let pendingDecisionPreservedCount: Int
    public let decisionPreservationRatio: Double
    public let noiseEventsFoldedCount: Int
    public let averageDiffLineReductionRatio: Double
    public let evaluatedDiffStoryCount: Int

    public init(
        rawEventCount: Int,
        storyRowCount: Int,
        rowReductionRatio: Double,
        falseMergeCount: Int,
        pendingDecisionInputCount: Int,
        pendingDecisionPreservedCount: Int,
        decisionPreservationRatio: Double,
        noiseEventsFoldedCount: Int,
        averageDiffLineReductionRatio: Double,
        evaluatedDiffStoryCount: Int
    ) {
        self.rawEventCount = rawEventCount
        self.storyRowCount = storyRowCount
        self.rowReductionRatio = rowReductionRatio
        self.falseMergeCount = falseMergeCount
        self.pendingDecisionInputCount = pendingDecisionInputCount
        self.pendingDecisionPreservedCount = pendingDecisionPreservedCount
        self.decisionPreservationRatio = decisionPreservationRatio
        self.noiseEventsFoldedCount = noiseEventsFoldedCount
        self.averageDiffLineReductionRatio = averageDiffLineReductionRatio
        self.evaluatedDiffStoryCount = evaluatedDiffStoryCount
    }
}

// MARK: - Deterministic Literal Anchor Extractor

/// Extracts verbatim literal anchors from raw event fields without hallucinating or normalizing away provenance.
public struct MiniBoxAnchorExtractor: Sendable {
    private static let webACLStopwords: Set<String> = [
        "acl", "all", "and", "audit", "blind", "check", "checks", "count", "coverage",
        "degraded", "detected", "empty", "for", "from", "healthy", "into", "is", "list",
        "listed", "missing", "name", "names", "none", "protected", "report", "rule",
        "rules", "status", "summary", "that", "the", "this", "total", "unprotected",
        "with", "without"
    ]

    public static func extract(from event: MiniBoxStoryEvent) -> [MiniBoxLiteralAnchor] {
        extract(
            title: event.title,
            body: event.body,
            fullContent: event.fullContent,
            dedupeKey: event.dedupeKey
        )
    }

    public static func extract(
        title: String,
        body: String,
        fullContent: String? = nil,
        dedupeKey: String? = nil
    ) -> [MiniBoxLiteralAnchor] {
        var combinedParts: [String] = []
        if !title.isEmpty { combinedParts.append(title) }
        if !body.isEmpty { combinedParts.append(body) }
        if let fullContent, !fullContent.isEmpty { combinedParts.append(fullContent) }
        let corpus = combinedParts.joined(separator: "\n")

        var anchors: [MiniBoxLiteralAnchor] = []
        var seenJoinKeys: Set<String> = []

        func appendUnique(_ anchor: MiniBoxLiteralAnchor) {
            if seenJoinKeys.insert(anchor.joinKey).inserted {
                anchors.append(anchor)
            }
        }

        // 1. Explicit dedupeKey (when non-empty)
        if let rawDedupe = dedupeKey?.trimmingCharacters(in: .whitespacesAndNewlines), !rawDedupe.isEmpty {
            appendUnique(MiniBoxLiteralAnchor(
                kind: .explicitDedupeKey,
                rawToken: rawDedupe,
                canonicalValue: rawDedupe.lowercased()
            ))
        }

        func charBefore(_ range: Range<String.Index>) -> Character? {
            range.lowerBound > corpus.startIndex ? corpus[corpus.index(before: range.lowerBound)] : nil
        }

        func charAfter(_ range: Range<String.Index>) -> Character? {
            range.upperBound < corpus.endIndex ? corpus[range.upperBound] : nil
        }

        func isWordChar(_ c: Character?) -> Bool {
            guard let c else { return false }
            return c.isLetter || c.isNumber || c == "_"
        }

        // 2. Literal incident IDs: inc_[a-zA-Z0-9_-]+
        let incidentRegex = /(inc_[A-Za-z0-9][A-Za-z0-9_-]*)/
        for match in corpus.matches(of: incidentRegex) {
            guard !isWordChar(charBefore(match.range)) else { continue }
            let token = String(match.output.1)
            appendUnique(MiniBoxLiteralAnchor(
                kind: .incidentID,
                rawToken: token,
                canonicalValue: token.lowercased()
            ))
        }

        // 3. Literal entity IDs: entity:[a-zA-Z0-9._:-]+
        let entityRegex = /(entity:[A-Za-z0-9._:-]+)/
        for match in corpus.matches(of: entityRegex) {
            guard !isWordChar(charBefore(match.range)) else { continue }
            let trimmed = trimTrailingSentencePunctuation(String(match.output.1))
            guard trimmed.count > "entity:".count else { continue }
            appendUnique(MiniBoxLiteralAnchor(
                kind: .entityID,
                rawToken: trimmed,
                canonicalValue: trimmed.lowercased()
            ))
        }

        // 4. IPv4 CIDRs: \b(?:\d{1,3}\.){3}\d{1,3}/\d{1,2}\b
        var cidrRanges: [Range<String.Index>] = []
        let cidrRegex = /(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\/(\d{1,2})/
        for match in corpus.matches(of: cidrRegex) {
            if let before = charBefore(match.range), before.isNumber || before == "." { continue }
            if let after = charAfter(match.range), after.isNumber { continue }
            guard let o1 = Int(match.output.1), (0...255).contains(o1),
                  let o2 = Int(match.output.2), (0...255).contains(o2),
                  let o3 = Int(match.output.3), (0...255).contains(o3),
                  let o4 = Int(match.output.4), (0...255).contains(o4),
                  let prefix = Int(match.output.5), (0...32).contains(prefix)
            else { continue }

            cidrRanges.append(match.range)
            let rawToken = String(corpus[match.range])
            let canonical = canonicalizeCIDR(o1: o1, o2: o2, o3: o3, o4: o4, prefix: prefix)
            appendUnique(MiniBoxLiteralAnchor(
                kind: .cidr,
                rawToken: rawToken,
                canonicalValue: canonical
            ))
        }

        // 5. Bare IPv4 addresses (non-CIDR, non-version-prefixed, preserved as metadata anchors)
        let ipRegex = /(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})/
        for match in corpus.matches(of: ipRegex) {
            if cidrRanges.contains(where: { $0.overlaps(match.range) }) { continue }
            if let before = charBefore(match.range), before.isLetter || before.isNumber || before == "." { continue }
            if let after = charAfter(match.range), after.isNumber || after == "." || after == "/" { continue }
            guard let o1 = Int(match.output.1), (0...255).contains(o1),
                  let o2 = Int(match.output.2), (0...255).contains(o2),
                  let o3 = Int(match.output.3), (0...255).contains(o3),
                  let o4 = Int(match.output.4), (0...255).contains(o4)
            else { continue }
            let rawToken = "\(o1).\(o2).\(o3).\(o4)"
            appendUnique(MiniBoxLiteralAnchor(
                kind: .ipAddress,
                rawToken: rawToken,
                canonicalValue: rawToken
            ))
        }

        // 6. AWS WebACL names: ARN, waf-*, webacl-*, and explicit WebACL[:=/ ]<id>
        let wafArnRegex = /arn:aws:wafv2:[a-z0-9-]+:\d{12}:(?:regional|global)\/webacl\/([A-Za-z0-9][A-Za-z0-9_.-]{1,63})\/[A-Za-z0-9-]+/
        for match in corpus.matches(of: wafArnRegex) {
            let name = trimTrailingSentencePunctuation(String(match.output.1))
            if isValidWebACLIdentifier(name, requireStructuredShape: false) {
                appendUnique(MiniBoxLiteralAnchor(
                    kind: .webACL,
                    rawToken: name,
                    canonicalValue: "webacl:\(name.lowercased())"
                ))
            }
        }

        let wafPrefixRegex = /((?:waf|webacl)-[A-Za-z0-9][A-Za-z0-9_.-]{1,63})/
        for match in corpus.matches(of: wafPrefixRegex) {
            if let before = charBefore(match.range), before.isLetter || before.isNumber || before == "_" || before == "-" {
                continue
            }
            let name = trimTrailingSentencePunctuation(String(match.output.1))
            if isValidWebACLIdentifier(name, requireStructuredShape: false) {
                appendUnique(MiniBoxLiteralAnchor(
                    kind: .webACL,
                    rawToken: name,
                    canonicalValue: "webacl:\(name.lowercased())"
                ))
            }
        }

        let webACLDelimitedRegex = /(?i)\bwebacl\s*[:=\/]\s*[`"']?([A-Za-z0-9][A-Za-z0-9_.-]{2,63})/
        for match in corpus.matches(of: webACLDelimitedRegex) {
            let name = trimTrailingSentencePunctuation(String(match.output.1))
            if isValidWebACLIdentifier(name, requireStructuredShape: false) {
                appendUnique(MiniBoxLiteralAnchor(
                    kind: .webACL,
                    rawToken: name,
                    canonicalValue: "webacl:\(name.lowercased())"
                ))
            }
        }

        let webACLSpacedRegex = /(?i)\bwebacl\s+[`"']?([A-Za-z0-9][A-Za-z0-9_.-]{2,63})/
        for match in corpus.matches(of: webACLSpacedRegex) {
            let name = trimTrailingSentencePunctuation(String(match.output.1))
            if isValidWebACLIdentifier(name, requireStructuredShape: true) {
                appendUnique(MiniBoxLiteralAnchor(
                    kind: .webACL,
                    rawToken: name,
                    canonicalValue: "webacl:\(name.lowercased())"
                ))
            }
        }

        // 7. Repo PR references: owner/repo#123 and bare PR #123
        var qualifiedPRNumbers: Set<String> = []
        let qualifiedPRRegex = /([A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+)#(\d+)\b/
        for match in corpus.matches(of: qualifiedPRRegex) {
            if let before = charBefore(match.range),
               before.isLetter || before.isNumber || before == "_" || before == "." || before == "/" || before == "-" {
                continue
            }
            let repo = String(match.output.1)
            let number = String(match.output.2)
            let rawToken = "\(repo)#\(number)"
            qualifiedPRNumbers.insert(number)
            appendUnique(MiniBoxLiteralAnchor(
                kind: .repoPR,
                rawToken: rawToken,
                canonicalValue: rawToken.lowercased()
            ))
        }

        let barePRRegex = /(?i)(PR\s*#(\d+))\b/
        for match in corpus.matches(of: barePRRegex) {
            guard !isWordChar(charBefore(match.range)) else { continue }
            let number = String(match.output.2)
            guard !qualifiedPRNumbers.contains(number) else { continue }
            let rawToken = String(match.output.1)
            appendUnique(MiniBoxLiteralAnchor(
                kind: .repoPR,
                rawToken: rawToken,
                canonicalValue: "pr#\(number)"
            ))
        }

        // 8. Commit SHAs (explicitly labeled 7-40 hex with letter+digit or full 40-char hex)
        let labeledSHARegex = /(?i)\b(?:commit|sha|rev|head)\s*[:=#]?\s*([0-9a-f]{7,40})\b/
        for match in corpus.matches(of: labeledSHARegex) {
            let sha = String(match.output.1)
            if isPlausibleCommitSHA(sha) {
                appendUnique(MiniBoxLiteralAnchor(
                    kind: .commitSHA,
                    rawToken: sha,
                    canonicalValue: sha.lowercased()
                ))
            }
        }

        let fullSHARegex = /([0-9a-f]{40})/
        for match in corpus.matches(of: fullSHARegex) {
            if let before = charBefore(match.range), before.isLetter || before.isNumber { continue }
            if let after = charAfter(match.range), after.isLetter || after.isNumber { continue }
            let sha = String(match.output.1)
            appendUnique(MiniBoxLiteralAnchor(
                kind: .commitSHA,
                rawToken: sha,
                canonicalValue: sha.lowercased()
            ))
        }

        // 9. Literal thread IDs
        let threadRegex = /((?:thread:|thr_|mcp:launch:)[A-Za-z0-9._:-]+)/
        for match in corpus.matches(of: threadRegex) {
            guard !isWordChar(charBefore(match.range)) else { continue }
            let trimmed = trimTrailingSentencePunctuation(String(match.output.1))
            guard trimmed.count > 4 else { continue }
            appendUnique(MiniBoxLiteralAnchor(
                kind: .threadID,
                rawToken: trimmed,
                canonicalValue: trimmed.lowercased()
            ))
        }

        return anchors.sorted { lhs, rhs in
            if lhs.kind.identityPrecedence != rhs.kind.identityPrecedence {
                return lhs.kind.identityPrecedence < rhs.kind.identityPrecedence
            }
            return lhs.canonicalValue < rhs.canonicalValue
        }
    }

    /// Normalizes volatile timestamps, dates, uptimes, and heartbeat counters for silent repeat comparison
    /// without altering numeric metrics, counts, anchors, or substantive prose.
    public static func normalizeVolatileProse(_ text: String) -> String {
        var result = text
        // ISO-8601 timestamps
        result = result.replacing(
            /\b\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?\b/,
            with: "<ts>"
        )
        // Standalone dates (YYYY-MM-DD or MM/DD/YYYY)
        result = result.replacing(/\b\d{4}-\d{2}-\d{2}\b/, with: "<date>")
        result = result.replacing(/\b\d{2}\/\d{2}\/\d{4}\b/, with: "<date>")
        // Wall-clock times (HH:MM[:SS] [TZ/AM/PM])
        result = result.replacing(
            /(?i)\b\d{1,2}:\d{2}(?::\d{2})?(?:\s*(?:utc|gmt|brt|est|edt|pst|pdt|am|pm))?\b/,
            with: "<time>"
        )
        // Relative time phrases ("5m ago", "12 minutes ago", "30s ago")
        result = result.replacing(
            /(?i)\b\d+\s*(?:ms|s|sec|secs|seconds?|m|min|mins|minutes?|h|hr|hrs|hours?|d|days?)\s+ago\b/,
            with: "<rel>"
        )
        // Uptime counters ("uptime 12h 05m", "uptime: 4d 3h")
        result = result.replacing(
            /(?i)\buptime\s*[:=]?\s*(?:\d+\s*[dhms]\s*)+/,
            with: "uptime <dur> "
        )
        // Heartbeat / poll / check / cycle sequence counters
        result = result.replacing(
            /(?i)\b(heartbeat|poll|check|cycle|tick)\s*#\d+\b/,
            with: { "\($0.1) #<seq>" }
        )
        // Collapse whitespace & case-fold
        result = result
            .lowercased()
            .replacing(/\s+/, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return result
    }

    // MARK: - Private Normalization Helpers

    private static func canonicalizeCIDR(o1: Int, o2: Int, o3: Int, o4: Int, prefix: Int) -> String {
        if prefix >= 24 {
            return "\(o1).\(o2).\(o3).0/24"
        }
        let ip: UInt32 = (UInt32(o1) << 24) | (UInt32(o2) << 16) | (UInt32(o3) << 8) | UInt32(o4)
        let mask: UInt32 = prefix == 0 ? 0 : (~UInt32(0) << UInt32(32 - prefix))
        let network = ip & mask
        let n1 = (network >> 24) & 0xFF
        let n2 = (network >> 16) & 0xFF
        let n3 = (network >> 8) & 0xFF
        let n4 = network & 0xFF
        return "\(n1).\(n2).\(n3).\(n4)/\(prefix)"
    }

    private static func trimTrailingSentencePunctuation(_ token: String) -> String {
        var result = token
        while let last = result.last, last == "." || last == ":" || last == "," || last == ";" || last == ")" || last == "]" {
            result.removeLast()
        }
        return result
    }

    private static func isValidWebACLIdentifier(_ token: String, requireStructuredShape: Bool) -> Bool {
        let lower = token.lowercased()
        guard lower.count >= 3, !webACLStopwords.contains(lower) else { return false }
        if !requireStructuredShape { return true }
        return lower.hasPrefix("waf-")
            || lower.hasPrefix("webacl-")
            || lower.hasSuffix("-acl")
            || lower.hasSuffix("_acl")
            || lower.hasSuffix("-webacl")
            || lower.contains("-")
            || lower.contains("_")
            || lower.contains(where: \.isNumber)
    }

    private static func isPlausibleCommitSHA(_ sha: String) -> Bool {
        guard sha.count >= 7 else { return false }
        if sha.count == 40 { return true }
        let hasDigit = sha.contains(where: \.isNumber)
        let hasHexLetter = sha.contains(where: { ("a"..."f").contains($0) || ("A"..."F").contains($0) })
        return hasDigit && hasHexLetter
    }
}

// MARK: - Story Graph & Diff Engine

/// Persistent situational intelligence engine implementing deterministic many-to-many story grouping,
/// independent decision branch preservation, silent `×N` noise folding, `lastSeenRevision` baseline diffs,
/// and `MiniBoxBench` corpus evaluation.
public struct MiniBoxStoryEngine: Sendable {
    public init() {}

    // MARK: - Build Stories

    /// Groups raw events into a deterministic many-to-many graph of `MiniBoxStory` instances.
    public func buildStories(from rawEvents: [MiniBoxStoryEvent]) -> [MiniBoxStory] {
        guard !rawEvents.isEmpty else { return [] }

        let sortedEvents = rawEvents.sorted(by: Self.chronologicalOrder)
        let annotated = sortedEvents.map { event -> AnnotatedEvent in
            let anchors = MiniBoxAnchorExtractor.extract(from: event)
            let strongAnchors = anchors.filter(\.isStrongJoinKey)
            let normalizedProse = Self.normalizedEventProse(event)
            let isDigest = Self.isMultiSituationDigest(event: event, strongAnchors: strongAnchors)
            return AnnotatedEvent(
                event: event,
                anchors: anchors,
                strongAnchors: strongAnchors,
                normalizedProse: normalizedProse,
                isMultiSituationDigest: isDigest
            )
        }

        // Phase 1: Cluster focused events (never bridging across conflicting incidents/PRs/CIDRs/entities)
        var focusedClusters: [StoryCluster] = []
        var digestClusters: [StoryCluster] = []

        for item in annotated {
            if item.isMultiSituationDigest {
                if let matchIndex = digestClusters.firstIndex(where: { cluster in
                    Self.canJoinDigestCluster(item, cluster: cluster)
                }) {
                    digestClusters[matchIndex].append(item)
                } else {
                    digestClusters.append(StoryCluster(initial: item, isDigest: true))
                }
                continue
            }

            if !item.strongAnchors.isEmpty {
                let candidateIndices = focusedClusters.indices.filter { idx in
                    Self.sharesStrongAnchor(item, with: focusedClusters[idx])
                        && !Self.hasIdentityConflict(item, with: focusedClusters[idx])
                }

                if candidateIndices.isEmpty {
                    focusedClusters.append(StoryCluster(initial: item, isDigest: false))
                } else if candidateIndices.count == 1 {
                    focusedClusters[candidateIndices[0]].append(item)
                } else {
                    // Merge matching clusters only if mutually conflict-free; otherwise attach ONLY if one
                    // cluster has a strictly unique higher-specificity anchor (never guess on a shared WebACL).
                    let canMergeAll = Self.areMutuallyConflictFree(indices: candidateIndices, in: focusedClusters)
                    if canMergeAll {
                        let primaryIdx = candidateIndices[0]
                        for mergeIdx in candidateIndices.dropFirst().reversed() {
                            let merged = focusedClusters.remove(at: mergeIdx)
                            focusedClusters[primaryIdx].absorb(merged)
                        }
                        focusedClusters[primaryIdx].append(item)
                    } else if let bestIdx = Self.uniqueBestMatchingClusterIndex(for: item, candidates: candidateIndices, in: focusedClusters) {
                        focusedClusters[bestIdx].append(item)
                    } else {
                        focusedClusters.append(StoryCluster(initial: item, isDigest: false))
                    }
                }
            } else {
                // Anchorless event: ONLY fold with same source + same channel + identical volatile-stripped prose
                // when neither side is a pending decision (never merge distinct prose alerts by source alone).
                if !item.event.hasPendingDecision,
                   let noiseIdx = focusedClusters.firstIndex(where: { cluster in
                       Self.canFoldAnchorlessInformational(item, into: cluster)
                   }) {
                    focusedClusters[noiseIdx].append(item)
                } else {
                    focusedClusters.append(StoryCluster(initial: item, isDigest: false))
                }
            }
        }

        // Phase 2: Materialize preliminary stories and compute deterministic IDs
        let allClusters = focusedClusters + digestClusters
        var preliminaryIDs = allClusters.map { Self.deterministicStoryID(for: $0) }
        // Resolve conflicting identities before cross-linking. Keep ordinary story keys unchanged.
        for (base, indices) in Dictionary(grouping: allClusters.indices, by: { preliminaryIDs[$0] }) where indices.count > 1 {
            for index in indices {
                let cluster = allClusters[index]
                let uniqueAnchors = cluster.items.flatMap(\.strongAnchors).filter { anchor in
                    !indices.contains { $0 != index && allClusters[$0].strongJoinKeys.contains(anchor.joinKey) }
                }
                let suffix = Self.selectPrimaryAnchor(from: uniqueAnchors)?.joinKey ?? "event:\(cluster.items[0].event.id)"
                preliminaryIDs[index] = "split:\(base.utf8.count):\(base):\(suffix)"
            }
        }

        // Phase 3: Compute many-to-many cross-links (shared secondary anchors like WebACL across distinct incidents,
        // plus multi-situation digests linked to every referenced story without merging histories).
        var linkedStoryMap: [Int: Set<String>] = [:]
        var linkedDigestEventsMap: [Int: [String]] = [:]

        var anchorToClusterIndices: [String: [Int]] = [:]
        for (idx, cluster) in allClusters.enumerated() {
            for key in cluster.strongJoinKeys {
                anchorToClusterIndices[key, default: []].append(idx)
            }
        }

        for indices in anchorToClusterIndices.values where indices.count > 1 {
            for i in indices {
                for j in indices where i != j {
                    linkedStoryMap[i, default: []].insert(preliminaryIDs[j])
                    if allClusters[j].isDigest && !allClusters[i].isDigest {
                        for digestItem in allClusters[j].items {
                            if !linkedDigestEventsMap[i, default: []].contains(digestItem.event.id) {
                                linkedDigestEventsMap[i, default: []].append(digestItem.event.id)
                            }
                        }
                    }
                }
            }
        }

        // Phase 4: Build final MiniBoxStory values with silent ×N noise folding & independent decision branches
        var stories: [MiniBoxStory] = []
        stories.reserveCapacity(allClusters.count)

        for (idx, cluster) in allClusters.enumerated() {
            let story = Self.materializeStory(
                id: preliminaryIDs[idx],
                cluster: cluster,
                linkedStoryIDs: Array(linkedStoryMap[idx] ?? []).sorted(),
                linkedDigestEventIDs: linkedDigestEventsMap[idx] ?? []
            )
            stories.append(story)
        }

        return stories.sorted { lhs, rhs in
            if lhs.latestTimestamp != rhs.latestTimestamp {
                return lhs.latestTimestamp > rhs.latestTimestamp
            }
            return lhs.id < rhs.id
        }
    }

    // MARK: - Baseline Diff (`lastSeenRevision`)

    /// Computes exact literal baseline diffs for a set of stories against explicit `[storyID: lastSeenRevision]` baselines.
    public func computeDiffs(
        stories: [MiniBoxStory],
        lastSeenRevisions: [String: Int]
    ) -> [String: MiniBoxStoryDiff] {
        var result: [String: MiniBoxStoryDiff] = [:]
        result.reserveCapacity(stories.count)
        for story in stories {
            let baseline = lastSeenRevisions[story.id] ?? 0
            result[story.id] = diff(for: story, lastSeenRevision: baseline)
        }
        return result
    }

    /// Computes exact literal lines, anchors, and decision branches that are NEW since `lastSeenRevision`.
    public func diff(for story: MiniBoxStory, lastSeenRevision: Int) -> MiniBoxStoryDiff {
        let foldedSet = Set(story.foldedEventIDs)
        let baselineEvents = story.events.filter { $0.revision <= lastSeenRevision }
        let unseenEvents = story.events.filter { $0.revision > lastSeenRevision }

        var baselineLineKeys: Set<String> = []
        var baselineAnchorKeys: Set<String> = []
        var baselineMaxPriority = -1

        for event in baselineEvents {
            for line in Self.literalLines(of: event) {
                baselineLineKeys.insert(Self.lineComparisonKey(line))
            }
            for anchor in MiniBoxAnchorExtractor.extract(from: event) {
                baselineAnchorKeys.insert(anchor.joinKey)
            }
            baselineMaxPriority = max(baselineMaxPriority, Self.priorityRank(event.priority))
        }

        var addedLines: [String] = []
        var seenAddedKeys: Set<String> = []
        var newAnchors: [MiniBoxLiteralAnchor] = []
        var seenNewAnchorKeys: Set<String> = []
        var unseenMaxPriority = -1
        var newFoldedNoiseCount = 0

        // Count unique new literal lines across unseen substantive events vs full story baseline
        let unseenSubstantive = unseenEvents.filter { !foldedSet.contains($0.id) }
        newFoldedNoiseCount = unseenEvents.count - unseenSubstantive.count

        for event in unseenSubstantive {
            let lines = Self.literalLines(of: event)
            for line in lines {
                let key = Self.lineComparisonKey(line)
                guard !key.isEmpty else { continue }
                if !baselineLineKeys.contains(key), seenAddedKeys.insert(key).inserted {
                    addedLines.append(line)
                }
            }

            for anchor in MiniBoxAnchorExtractor.extract(from: event) {
                if !baselineAnchorKeys.contains(anchor.joinKey) && seenNewAnchorKeys.insert(anchor.joinKey).inserted {
                    newAnchors.append(anchor)
                }
            }
            unseenMaxPriority = max(unseenMaxPriority, Self.priorityRank(event.priority))
        }

        let unchangedLineCount = baselineLineKeys.count
        let totalCurrentLineCount = unchangedLineCount + addedLines.count

        let newDecisionBranches = story.decisionBranches.filter { branch in
            branch.isPending && branch.revision > lastSeenRevision
        }

        let priorityEscalated = !baselineEvents.isEmpty && unseenMaxPriority > baselineMaxPriority
        let hasMaterialChange = !addedLines.isEmpty
            || !newDecisionBranches.isEmpty
            || !newAnchors.isEmpty
            || priorityEscalated

        return MiniBoxStoryDiff(
            storyID: story.id,
            lastSeenRevision: lastSeenRevision,
            currentRevision: story.currentRevision,
            addedLines: addedLines,
            unchangedLineCount: unchangedLineCount,
            totalCurrentLineCount: totalCurrentLineCount,
            newDecisionBranches: newDecisionBranches,
            newAnchors: newAnchors,
            newAnchorCount: newAnchors.count,
            priorityEscalated: priorityEscalated,
            newFoldedNoiseCount: newFoldedNoiseCount,
            hasMaterialChange: hasMaterialChange
        )
    }

    /// Derives baseline `[storyID: lastSeenRevision]` from events already marked `isRead == true`.
    public func inferredLastSeenRevisions(from stories: [MiniBoxStory]) -> [String: Int] {
        var map: [String: Int] = [:]
        for story in stories {
            if let maxReadRev = story.events.filter(\.isRead).map(\.revision).max() {
                map[story.id] = maxReadRev
            }
        }
        return map
    }

    // MARK: - Automated MiniBoxBench Scorer

    /// Evaluates the engine against a ground-truth labeled corpus and returns quantitative `MiniBoxBench` metrics.
    public func evaluateBench(
        corpus: [MiniBoxBenchLabeledEvent],
        lastSeenRevisions: [String: Int]? = nil
    ) -> MiniBoxStoryBenchReport {
        let events = corpus.map(\.event)
        let labelByEventID = Dictionary(uniqueKeysWithValues: corpus.map { ($0.event.id, $0.groundTruthSituationID) })

        let stories = buildStories(from: events)
        let rawEventCount = events.count
        let storyRowCount = stories.count
        let rowReductionRatio: Double = rawEventCount > 0
            ? Double(rawEventCount - storyRowCount) / Double(rawEventCount)
            : 0.0

        // False merge count: any story grouping events from > 1 ground-truth situation
        var falseMergeCount = 0
        for story in stories {
            let distinctGroundTruths = Set(story.events.compactMap { labelByEventID[$0.id] })
            if distinctGroundTruths.count > 1 {
                falseMergeCount += distinctGroundTruths.count - 1
            }
        }

        // Pending decision preservation: distinct pending decision IDs in input vs preserved branches
        var inputDecisionKeys: Set<String> = []
        for event in events where event.hasPendingDecision {
            inputDecisionKeys.insert(Self.canonicalDecisionKey(for: event))
        }
        var preservedDecisionKeys: Set<String> = []
        for story in stories {
            for branch in story.decisionBranches where branch.isPending {
                preservedDecisionKeys.insert(branch.id)
            }
        }
        let pendingDecisionInputCount = inputDecisionKeys.count
        let pendingDecisionPreservedCount = inputDecisionKeys.intersection(preservedDecisionKeys).count
        let decisionPreservationRatio: Double = pendingDecisionInputCount > 0
            ? Double(pendingDecisionPreservedCount) / Double(pendingDecisionInputCount)
            : 1.0

        let noiseEventsFoldedCount = stories.reduce(0) { $0 + $1.foldedNoiseCount }

        // Diff line reduction ratio across stories with a prior seen baseline and new unread revisions
        let baselines = lastSeenRevisions ?? inferredLastSeenRevisions(from: stories)
        let diffs = computeDiffs(stories: stories, lastSeenRevisions: baselines)
        var diffRatios: [Double] = []
        for story in stories {
            guard let baseline = baselines[story.id], baseline > 0,
                  story.currentRevision > baseline,
                  let storyDiff = diffs[story.id],
                  storyDiff.totalCurrentLineCount > 0
            else { continue }
            diffRatios.append(storyDiff.lineReductionRatio)
        }
        let averageDiffLineReductionRatio: Double = diffRatios.isEmpty
            ? 0.0
            : diffRatios.reduce(0.0, +) / Double(diffRatios.count)

        return MiniBoxStoryBenchReport(
            rawEventCount: rawEventCount,
            storyRowCount: storyRowCount,
            rowReductionRatio: rowReductionRatio,
            falseMergeCount: falseMergeCount,
            pendingDecisionInputCount: pendingDecisionInputCount,
            pendingDecisionPreservedCount: pendingDecisionPreservedCount,
            decisionPreservationRatio: decisionPreservationRatio,
            noiseEventsFoldedCount: noiseEventsFoldedCount,
            averageDiffLineReductionRatio: averageDiffLineReductionRatio,
            evaluatedDiffStoryCount: diffRatios.count
        )
    }

    // MARK: - Internal Clustering & Materialization Helpers

    private struct AnnotatedEvent {
        let event: MiniBoxStoryEvent
        let anchors: [MiniBoxLiteralAnchor]
        let strongAnchors: [MiniBoxLiteralAnchor]
        let normalizedProse: String
        let isMultiSituationDigest: Bool

        var strongJoinKeys: Set<String> { Set(strongAnchors.map(\.joinKey)) }
        var incidentKeys: Set<String> { Set(strongAnchors.filter { $0.kind == .incidentID }.map(\.canonicalValue)) }
        var repoPRKeys: Set<String> { Set(strongAnchors.filter { $0.kind == .repoPR }.map(\.canonicalValue)) }
        var cidrKeys: Set<String> { Set(strongAnchors.filter { $0.kind == .cidr }.map(\.canonicalValue)) }
        var entityKeys: Set<String> { Set(strongAnchors.filter { $0.kind == .entityID }.map(\.canonicalValue)) }
    }

    private struct StoryCluster {
        var items: [AnnotatedEvent]
        let isDigest: Bool
        var strongJoinKeys: Set<String>
        var incidentKeys: Set<String>
        var repoPRKeys: Set<String>
        var cidrKeys: Set<String>
        var entityKeys: Set<String>

        init(initial: AnnotatedEvent, isDigest: Bool) {
            self.items = [initial]
            self.isDigest = isDigest
            self.strongJoinKeys = initial.strongJoinKeys
            self.incidentKeys = initial.incidentKeys
            self.repoPRKeys = initial.repoPRKeys
            self.cidrKeys = initial.cidrKeys
            self.entityKeys = initial.entityKeys
        }

        mutating func append(_ item: AnnotatedEvent) {
            items.append(item)
            strongJoinKeys.formUnion(item.strongJoinKeys)
            incidentKeys.formUnion(item.incidentKeys)
            repoPRKeys.formUnion(item.repoPRKeys)
            cidrKeys.formUnion(item.cidrKeys)
            entityKeys.formUnion(item.entityKeys)
        }

        mutating func absorb(_ other: StoryCluster) {
            items.append(contentsOf: other.items)
            strongJoinKeys.formUnion(other.strongJoinKeys)
            incidentKeys.formUnion(other.incidentKeys)
            repoPRKeys.formUnion(other.repoPRKeys)
            cidrKeys.formUnion(other.cidrKeys)
            entityKeys.formUnion(other.entityKeys)
        }
    }

    private static func chronologicalOrder(_ lhs: MiniBoxStoryEvent, _ rhs: MiniBoxStoryEvent) -> Bool {
        if lhs.timestamp != rhs.timestamp {
            return lhs.timestamp < rhs.timestamp
        }
        if lhs.revision != rhs.revision {
            return lhs.revision < rhs.revision
        }
        return lhs.id < rhs.id
    }

    private static func isMultiSituationDigest(event: MiniBoxStoryEvent, strongAnchors: [MiniBoxLiteralAnchor]) -> Bool {
        guard !event.hasPendingDecision else { return false }
        let distinctIncidents = Set(strongAnchors.filter { $0.kind == .incidentID }.map(\.canonicalValue))
        if distinctIncidents.count >= 2 { return true }
        let distinctPRs = Set(strongAnchors.filter { $0.kind == .repoPR }.map(\.canonicalValue))
        if distinctPRs.count >= 2 { return true }
        if distinctIncidents.isEmpty && distinctPRs.isEmpty {
            let distinctCIDRs = Set(strongAnchors.filter { $0.kind == .cidr }.map(\.canonicalValue))
            if distinctCIDRs.count >= 2 { return true }
        }
        return false
    }

    private static func canJoinDigestCluster(_ item: AnnotatedEvent, cluster: StoryCluster) -> Bool {
        guard let first = cluster.items.first else { return false }
        if let lhsKey = item.event.dedupeKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !lhsKey.isEmpty,
           let rhsKey = first.event.dedupeKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rhsKey.isEmpty,
           lhsKey.lowercased() == rhsKey.lowercased() {
            return true
        }
        return item.event.source.lowercased() == first.event.source.lowercased()
            && item.event.channel.lowercased() == first.event.channel.lowercased()
            && item.normalizedProse == first.normalizedProse
    }

    private static func sharesStrongAnchor(_ item: AnnotatedEvent, with cluster: StoryCluster) -> Bool {
        !item.strongJoinKeys.isDisjoint(with: cluster.strongJoinKeys)
    }

    private static func hasIdentityConflict(_ item: AnnotatedEvent, with cluster: StoryCluster) -> Bool {
        if !item.incidentKeys.isEmpty && !cluster.incidentKeys.isEmpty
            && item.incidentKeys.isDisjoint(with: cluster.incidentKeys) {
            return true
        }
        if !item.repoPRKeys.isEmpty && !cluster.repoPRKeys.isEmpty
            && item.repoPRKeys.isDisjoint(with: cluster.repoPRKeys) {
            return true
        }
        let sharesIncident = !item.incidentKeys.isEmpty
            && !cluster.incidentKeys.isEmpty
            && !item.incidentKeys.isDisjoint(with: cluster.incidentKeys)
        if !sharesIncident {
            if !item.cidrKeys.isEmpty && !cluster.cidrKeys.isEmpty
                && item.cidrKeys.isDisjoint(with: cluster.cidrKeys) {
                return true
            }
            if !item.entityKeys.isEmpty && !cluster.entityKeys.isEmpty
                && item.entityKeys.isDisjoint(with: cluster.entityKeys) {
                return true
            }
        }
        return false
    }

    private static func hasClusterConflict(_ lhs: StoryCluster, _ rhs: StoryCluster) -> Bool {
        if !lhs.incidentKeys.isEmpty && !rhs.incidentKeys.isEmpty
            && lhs.incidentKeys.isDisjoint(with: rhs.incidentKeys) {
            return true
        }
        if !lhs.repoPRKeys.isEmpty && !rhs.repoPRKeys.isEmpty
            && lhs.repoPRKeys.isDisjoint(with: rhs.repoPRKeys) {
            return true
        }
        let sharesIncident = !lhs.incidentKeys.isEmpty
            && !rhs.incidentKeys.isEmpty
            && !lhs.incidentKeys.isDisjoint(with: rhs.incidentKeys)
        if !sharesIncident {
            if !lhs.cidrKeys.isEmpty && !rhs.cidrKeys.isEmpty
                && lhs.cidrKeys.isDisjoint(with: rhs.cidrKeys) {
                return true
            }
            if !lhs.entityKeys.isEmpty && !rhs.entityKeys.isEmpty
                && lhs.entityKeys.isDisjoint(with: rhs.entityKeys) {
                return true
            }
        }
        return false
    }

    private static func areMutuallyConflictFree(indices: [Int], in clusters: [StoryCluster]) -> Bool {
        for i in 0..<indices.count {
            for j in (i + 1)..<indices.count {
                if hasClusterConflict(clusters[indices[i]], clusters[indices[j]]) {
                    return false
                }
            }
        }
        return true
    }

    private static func uniqueBestMatchingClusterIndex(
        for item: AnnotatedEvent,
        candidates: [Int],
        in clusters: [StoryCluster]
    ) -> Int? {
        var scored: [(index: Int, rank: Int)] = []
        scored.reserveCapacity(candidates.count)
        for idx in candidates {
            let shared = item.strongAnchors.filter { clusters[idx].strongJoinKeys.contains($0.joinKey) }
            let rank = shared.map(\.kind.identityPrecedence).min() ?? Int.max
            scored.append((idx, rank))
        }
        guard let bestRank = scored.map(\.rank).min(),
              bestRank <= AnchorKind.explicitDedupeKey.identityPrecedence
        else { return nil }
        let winners = scored.filter { $0.rank == bestRank }
        return winners.count == 1 ? winners[0].index : nil
    }

    private static func canFoldAnchorlessInformational(_ item: AnnotatedEvent, into cluster: StoryCluster) -> Bool {
        guard cluster.strongJoinKeys.isEmpty,
              !item.event.hasPendingDecision,
              !item.normalizedProse.isEmpty,
              let representative = cluster.items.first,
              !representative.event.hasPendingDecision
        else { return false }

        return item.event.source.lowercased() == representative.event.source.lowercased()
            && item.event.channel.lowercased() == representative.event.channel.lowercased()
            && item.normalizedProse == representative.normalizedProse
    }

    private static func deterministicStoryID(for cluster: StoryCluster) -> String {
        let allStrong = cluster.items.flatMap(\.strongAnchors)
        if cluster.isDigest {
            if let dedupe = allStrong.first(where: { $0.kind == .explicitDedupeKey }) {
                return "story:digest:\(dedupe.canonicalValue)"
            }
            let first = cluster.items[0]
            return "story:digest:\(first.event.source.lowercased()):\(stableHexHash(first.normalizedProse))"
        }

        if let primary = selectPrimaryAnchor(from: allStrong) {
            return "story:\(primary.kind.rawValue):\(primary.canonicalValue)"
        }

        let first = cluster.items[0]
        if cluster.items.count > 1 {
            return "story:stream:\(first.event.source.lowercased()):\(first.event.channel.lowercased()):\(stableHexHash(first.normalizedProse))"
        }
        return "story:event:\(first.event.id)"
    }

    private static func selectPrimaryAnchor(from strongAnchors: [MiniBoxLiteralAnchor]) -> MiniBoxLiteralAnchor? {
        strongAnchors.min { lhs, rhs in
            if lhs.kind.identityPrecedence != rhs.kind.identityPrecedence {
                return lhs.kind.identityPrecedence < rhs.kind.identityPrecedence
            }
            return lhs.canonicalValue < rhs.canonicalValue
        }
    }

    private static func materializeStory(
        id: String,
        cluster: StoryCluster,
        linkedStoryIDs: [String],
        linkedDigestEventIDs: [String]
    ) -> MiniBoxStory {
        let orderedItems = cluster.items.sorted { chronologicalOrder($0.event, $1.event) }
        let orderedEvents = orderedItems.map(\.event)

        // Collect unique anchors across the story
        var anchorMap: [String: MiniBoxLiteralAnchor] = [:]
        for item in orderedItems {
            for anchor in item.anchors where anchorMap[anchor.joinKey] == nil {
                anchorMap[anchor.joinKey] = anchor
            }
        }
        let allAnchors = anchorMap.values.sorted { lhs, rhs in
            if lhs.kind.identityPrecedence != rhs.kind.identityPrecedence {
                return lhs.kind.identityPrecedence < rhs.kind.identityPrecedence
            }
            return lhs.canonicalValue < rhs.canonicalValue
        }
        let strongAnchors = allAnchors.filter(\.isStrongJoinKey)
        let primaryAnchor = cluster.isDigest ? nil : selectPrimaryAnchor(from: strongAnchors)

        // Silent ×N noise folding & priority escalation detection
        var substantiveEventIDs: [String] = []
        var foldedEventIDs: [String] = []
        var seenLineKeys: Set<String> = []
        var seenAnchorKeys: Set<String> = []
        var seenProseFingerprints: Set<String> = []
        var runningMaxPriorityRank = -1
        var highestPriority = orderedEvents[0].priority
        var hasPriorityEscalation = false

        // Independent decision branches keyed by canonical decision key
        var branchOrder: [String] = []
        var branchMap: [String: MiniBoxStoryBranch] = [:]

        for (index, item) in orderedItems.enumerated() {
            let event = item.event
            let eventPriorityRank = priorityRank(event.priority)
            let escalated = index > 0 && eventPriorityRank > runningMaxPriorityRank

            if eventPriorityRank > runningMaxPriorityRank {
                runningMaxPriorityRank = eventPriorityRank
                highestPriority = event.priority
            }
            if escalated {
                hasPriorityEscalation = true
            }

            if event.hasPendingDecision {
                let branchID = canonicalDecisionKey(for: event)
                let explicitDecisionID = event.decisionID?.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedDecisionID = (explicitDecisionID?.isEmpty == false) ? explicitDecisionID! : branchID
                let branch = MiniBoxStoryBranch(
                    id: branchID,
                    decisionID: resolvedDecisionID,
                    eventID: event.id,
                    source: event.source,
                    title: event.title,
                    summary: event.body,
                    priority: event.priority,
                    revision: event.revision,
                    timestamp: event.timestamp,
                    isPending: true,
                    isRead: event.isRead,
                    anchors: item.anchors
                )
                if branchMap[branchID] == nil {
                    branchOrder.append(branchID)
                }
                branchMap[branchID] = branch
            }

            let eventLineKeys = Set(literalLines(of: event).map(lineComparisonKey).filter { !$0.isEmpty })
            let eventAnchorKeys = Set(item.strongAnchors.map(\.joinKey))

            let hasNewEvidence = !eventLineKeys.isSubset(of: seenLineKeys)
            let hasNewAnchor = !eventAnchorKeys.isSubset(of: seenAnchorKeys)
            let isRepeatProse = seenProseFingerprints.contains(item.normalizedProse)

            let isSilentNoiseRepeat = index > 0
                && !event.hasPendingDecision
                && !escalated
                && !hasNewAnchor
                && (isRepeatProse || !hasNewEvidence)

            if isSilentNoiseRepeat {
                foldedEventIDs.append(event.id)
            } else {
                substantiveEventIDs.append(event.id)
                seenLineKeys.formUnion(eventLineKeys)
                seenAnchorKeys.formUnion(eventAnchorKeys)
                if !item.normalizedProse.isEmpty {
                    seenProseFingerprints.insert(item.normalizedProse)
                }
            }
        }

        let decisionBranches = branchOrder.compactMap { branchMap[$0] }

        // Preserve literal anchor provenance in displayTitle
        let latestSubstantiveEvent = orderedEvents.last(where: { substantiveEventIDs.contains($0.id) }) ?? orderedEvents[orderedEvents.count - 1]
        let displayTitle: String
        if let primaryAnchor, !latestSubstantiveEvent.title.localizedCaseInsensitiveContains(primaryAnchor.rawToken) {
            displayTitle = "\(primaryAnchor.rawToken) · \(latestSubstantiveEvent.title)"
        } else {
            displayTitle = latestSubstantiveEvent.title
        }

        var uniqueSources: [String] = []
        var uniqueChannels: [String] = []
        for event in orderedEvents {
            if !uniqueSources.contains(event.source) { uniqueSources.append(event.source) }
            if !uniqueChannels.contains(event.channel) { uniqueChannels.append(event.channel) }
        }

        let currentRevision = orderedEvents.map(\.revision).max() ?? 1
        let unreadCount = orderedEvents.filter { !$0.isRead }.count

        return MiniBoxStory(
            id: id,
            primaryAnchor: primaryAnchor,
            anchors: allAnchors,
            strongAnchors: strongAnchors,
            displayTitle: displayTitle,
            sources: uniqueSources,
            channels: uniqueChannels,
            events: orderedEvents,
            substantiveEventIDs: substantiveEventIDs,
            foldedEventIDs: foldedEventIDs,
            foldedNoiseCount: foldedEventIDs.count,
            decisionBranches: decisionBranches,
            linkedStoryIDs: linkedStoryIDs,
            linkedDigestEventIDs: linkedDigestEventIDs,
            isMultiSituationDigest: cluster.isDigest,
            highestPriority: highestPriority,
            hasPriorityEscalation: hasPriorityEscalation,
            currentRevision: currentRevision,
            firstTimestamp: orderedEvents[0].timestamp,
            latestTimestamp: orderedEvents[orderedEvents.count - 1].timestamp,
            unreadCount: unreadCount
        )
    }

    private static func canonicalDecisionKey(for event: MiniBoxStoryEvent) -> String {
        if let raw = event.decisionID?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return raw
        }
        return "event:\(event.id)"
    }

    private static func normalizedEventProse(_ event: MiniBoxStoryEvent) -> String {
        let parts = [event.title, event.body, event.fullContent ?? ""]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return MiniBoxAnchorExtractor.normalizeVolatileProse(parts.joined(separator: "\n"))
    }

    private static func literalLines(of event: MiniBoxStoryEvent) -> [String] {
        var rawBlocks: [String] = []
        if !event.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawBlocks.append(event.title)
        }
        if !event.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawBlocks.append(event.body)
        }
        if let fullContent = event.fullContent,
           !fullContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawBlocks.append(fullContent)
        }

        var lines: [String] = []
        for block in rawBlocks {
            for segment in block.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
                let trimmed = String(segment).trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    lines.append(trimmed)
                }
            }
        }
        return lines
    }

    private static func lineComparisonKey(_ line: String) -> String {
        MiniBoxAnchorExtractor.normalizeVolatileProse(line)
    }

    private static func priorityRank(_ priority: String) -> Int {
        switch priority.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "low", "noise", "debug", "trace":
            return 0
        case "", "info", "normal", "default":
            return 1
        case "medium", "notice", "warning", "warn", "elevated":
            return 2
        case "high", "urgent", "important":
            return 3
        case "breaking", "critical", "emergency", "p0", "sev0", "sev1":
            return 4
        default:
            return 1
        }
    }

    /// Deterministic FNV-1a 64-bit hash (stable across processes, pure Foundation, zero external dependencies).
    private static func stableHexHash(_ input: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in input.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(format: "%016llx", hash)
    }
}
