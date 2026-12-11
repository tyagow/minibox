import AppKit
import CryptoKit
import Foundation
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Deterministic Content Fingerprinting

public enum PrismContentFingerprint {
    /// Normalizes `sourceText` (trims + collapses consecutive whitespace to `" "`) and computes
    /// a deterministic 64-character lowercase hex SHA-256 fingerprint across text, image, system context, and extra key.
    /// Returns `""` when both normalized text and image are empty.
    public static func make(
        sourceText: String,
        imagePNGData: Data? = nil,
        systemContextID: String? = nil,
        extraKey: String? = nil
    ) -> String {
        let normalizedText = normalizeWhitespace(sourceText)
        let hasImage = imagePNGData.map { !$0.isEmpty } ?? false
        guard !normalizedText.isEmpty || hasImage else { return "" }

        var hasher = SHA256()
        hasher.update(data: Data("v1|text:".utf8))
        hasher.update(data: Data(normalizedText.utf8))
        hasher.update(data: Data("|img:".utf8))
        if let imagePNGData, !imagePNGData.isEmpty {
            let imageHash = hexString(SHA256.hash(data: imagePNGData))
            hasher.update(data: Data(imageHash.utf8))
        } else {
            hasher.update(data: Data("none".utf8))
        }
        hasher.update(data: Data("|sys:".utf8))
        hasher.update(data: Data((systemContextID ?? "none").utf8))
        hasher.update(data: Data("|extra:".utf8))
        hasher.update(data: Data((extraKey ?? "").utf8))
        return hexString(hasher.finalize())
    }

    private static func normalizeWhitespace(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return trimmed.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func hexString(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Lightweight Per-Item Memory & Reusable System Contexts

/// Persistent lightweight memory attached to a single Prism session/item.
/// Automatically injected into follow-up prompts so returning to an item days later preserves continuity.
public struct PrismItemMemory: Codable, Equatable, Sendable {
    public var summary: String
    public var notes: [String]
    public var updatedAt: Date

    public init(summary: String = "", notes: [String] = [], updatedAt: Date = Date()) {
        self.summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = notes
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self.updatedAt = updatedAt
    }

    public var isEmpty: Bool {
        summary.isEmpty && notes.isEmpty
    }

    public var noteCount: Int {
        notes.count + (summary.isEmpty ? 0 : 1)
    }

    /// Formats a compact, token-efficient memory block for prompt injection.
    public func promptBlock() -> String? {
        guard !isEmpty else { return nil }
        var lines: [String] = []
        if !summary.isEmpty {
            lines.append("Summary: \(summary)")
        }
        if !notes.isEmpty {
            lines.append("Remembered facts & decisions:")
            for note in notes.prefix(12) {
                lines.append("- \(note)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// Lightweight loadable system context ("Carregar Sistema") — can be a curated preset,
/// custom inline instructions, or a local file (`CLAUDE.md`, `README.md`, spec, persona).
public struct PrismSystemContext: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var instructions: String
    public var sourceFilePath: String?

    public init(
        id: String = UUID().uuidString,
        name: String,
        instructions: String,
        sourceFilePath: String? = nil
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceFilePath = sourceFilePath
    }

    public var isFileBacked: Bool {
        sourceFilePath != nil
    }

    public var shortLabel: String {
        if let path = sourceFilePath {
            return URL(fileURLWithPath: path).lastPathComponent
        }
        return name
    }

    public static let maxLoadedFileCharacters = 16_000

    /// Loads a local text/markdown/spec file safely (capped at 16KB to keep prompts fast & lightweight).
    public static func loadFromFile(url: URL) throws -> PrismSystemContext {
        let raw = try String(contentsOf: url, encoding: .utf8)
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let capped: String
        if trimmed.count > maxLoadedFileCharacters {
            capped = String(trimmed.prefix(maxLoadedFileCharacters)) + "\n\n[truncated for lightweight context]"
        } else {
            capped = trimmed
        }
        return PrismSystemContext(
            id: "file:\(url.path)",
            name: url.lastPathComponent,
            instructions: capped,
            sourceFilePath: url.path
        )
    }

    /// Built-in crisp system presets ready to load in 1 click.
    public static let builtInPresets: [PrismSystemContext] = [
        PrismSystemContext(
            id: "preset.staff-engineer",
            name: "Staff Engineer",
            instructions: """
            Act as a pragmatic Staff Software Engineer. Focus on architecture trade-offs, failure modes, performance bottlenecks, edge cases, and crisp concrete diffs or next steps. Skip generic textbook advice.
            """
        ),
        PrismSystemContext(
            id: "preset.exec-deslop",
            name: "Executive De-Slop",
            instructions: """
            Strip all filler and corporate phrasing. Surface only: (1) decisions requiring my call, (2) hard numbers/facts/dates, and (3) hidden risks or missing assumptions. Keep responses tight and scannable.
            """
        ),
        PrismSystemContext(
            id: "preset.ptbr-clear",
            name: "PT-BR Claro",
            instructions: """
            Responda sempre em português brasileiro natural, direto e cristalino — mesmo que o texto de entrada esteja em inglês. Use frases curtas, analogias simples quando ajudar e destaque o que realmente importa.
            """
        ),
        PrismSystemContext(
            id: "preset.product-strategy",
            name: "Product & Strategy",
            instructions: """
            Analyze from a sharp product builder perspective: user pain, highest-leverage 20% slice, scope cuts, positioning, and clear risks. Be opinionated and concrete.
            """
        )
    ]
}

// MARK: - Serializable Turn & Session Records

public struct PrismStoredTurn: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let prompt: String?
    public let displayPrompt: String?
    public var markdown: String
    public var visualKind: PrismVisualKind?
    public var visualSource: String?
    public var visualCaption: String?
    public var deSlopReport: DeSlopReport?
    public var calmBrief: PrismCalmBrief?
    public var webSources: [PrismWebSource]?
    public var metrics: String?
    public var error: String?
    public let tier: PrismTier

    public init(
        id: UUID = UUID(),
        prompt: String?,
        displayPrompt: String? = nil,
        markdown: String,
        visualKind: PrismVisualKind? = nil,
        visualSource: String? = nil,
        visualCaption: String? = nil,
        deSlopReport: DeSlopReport? = nil,
        calmBrief: PrismCalmBrief? = nil,
        webSources: [PrismWebSource]? = nil,
        metrics: String? = nil,
        error: String? = nil,
        tier: PrismTier
    ) {
        self.id = id
        self.prompt = prompt
        self.displayPrompt = displayPrompt
        self.markdown = markdown
        self.visualKind = visualKind
        self.visualSource = visualSource
        self.visualCaption = visualCaption
        self.deSlopReport = deSlopReport
        self.calmBrief = calmBrief
        self.webSources = webSources
        self.metrics = metrics
        self.error = error
        self.tier = tier
    }

    public var visualArtifact: PrismVisualArtifact? {
        guard let visualKind, let visualSource, !visualSource.isEmpty else { return nil }
        return PrismVisualArtifact.make(kind: visualKind, source: visualSource)
    }
}

/// 1-click quick filter categories for Prism session history (Rail & Hub).
public enum PrismSessionFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case chat
    case youtube
    case transcript
    case screenshot

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "All"
        case .chat: return "Chat"
        case .youtube: return "YouTube"
        case .transcript: return "Transcript"
        case .screenshot: return "Screenshot"
        }
    }

    public var compactLabel: String {
        switch self {
        case .all: return "All"
        case .chat: return "Chat"
        case .youtube: return "YT"
        case .transcript: return "Transc."
        case .screenshot: return "Snap"
        }
    }

    public var symbolName: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .chat: return "bubble.left.and.text.bubble.right.fill"
        case .youtube: return "play.rectangle.fill"
        case .transcript: return "doc.text.fill"
        case .screenshot: return "photo.fill"
        }
    }

    public var tintColor: Color {
        switch self {
        case .all: return Color(red: 0.36, green: 0.44, blue: 0.96)
        case .chat: return Color(red: 0.22, green: 0.78, blue: 0.56)
        case .youtube: return Color(red: 0.92, green: 0.24, blue: 0.22)
        case .transcript: return Color(red: 0.96, green: 0.62, blue: 0.12)
        case .screenshot: return Color(red: 0.22, green: 0.68, blue: 0.96)
        }
    }
}

/// Tiny index entry kept in `index.json` so listing/searching hundreds of sessions stays < 2ms.
public struct PrismSessionSummary: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var sourceAppName: String
    public var captureMethod: String
    public var wordCount: Int
    public var preview: String
    public let createdAt: Date
    public var updatedAt: Date
    public var turnCount: Int
    public var hasImage: Bool
    public var hasVisual: Bool
    public var audioFilePath: String?
    public var memorySummary: String
    public var memoryNoteCount: Int
    public var systemContextName: String?
    public var isPinned: Bool
    public var contentFingerprint: String?
    public var modelBadge: String?
    public var workspacePath: String?

    public init(
        id: UUID,
        title: String,
        sourceAppName: String,
        captureMethod: String = "",
        wordCount: Int = 0,
        preview: String,
        createdAt: Date,
        updatedAt: Date,
        turnCount: Int,
        hasImage: Bool,
        hasVisual: Bool,
        audioFilePath: String? = nil,
        memorySummary: String = "",
        memoryNoteCount: Int = 0,
        systemContextName: String? = nil,
        isPinned: Bool = false,
        contentFingerprint: String? = nil,
        modelBadge: String? = nil,
        workspacePath: String? = nil
    ) {
        self.id = id
        self.title = title
        self.sourceAppName = sourceAppName
        self.captureMethod = captureMethod
        self.wordCount = wordCount
        self.preview = preview
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.turnCount = turnCount
        self.hasImage = hasImage
        self.hasVisual = hasVisual
        self.audioFilePath = audioFilePath
        self.memorySummary = memorySummary
        self.memoryNoteCount = memoryNoteCount
        self.systemContextName = systemContextName
        self.isPinned = isPinned
        self.contentFingerprint = contentFingerprint
        self.modelBadge = modelBadge
        self.workspacePath = workspacePath
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, sourceAppName, captureMethod, wordCount, preview
        case createdAt, updatedAt, turnCount, hasImage, hasVisual
        case audioFilePath, memorySummary, memoryNoteCount, systemContextName, isPinned
        case contentFingerprint, modelBadge, workspacePath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        sourceAppName = try c.decode(String.self, forKey: .sourceAppName)
        captureMethod = try c.decodeIfPresent(String.self, forKey: .captureMethod) ?? ""
        wordCount = try c.decodeIfPresent(Int.self, forKey: .wordCount) ?? 0
        preview = try c.decode(String.self, forKey: .preview)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        turnCount = try c.decode(Int.self, forKey: .turnCount)
        hasImage = try c.decode(Bool.self, forKey: .hasImage)
        hasVisual = try c.decode(Bool.self, forKey: .hasVisual)
        audioFilePath = try c.decodeIfPresent(String.self, forKey: .audioFilePath)
        memorySummary = try c.decodeIfPresent(String.self, forKey: .memorySummary) ?? ""
        memoryNoteCount = try c.decodeIfPresent(Int.self, forKey: .memoryNoteCount) ?? 0
        systemContextName = try c.decodeIfPresent(String.self, forKey: .systemContextName)
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        contentFingerprint = try c.decodeIfPresent(String.self, forKey: .contentFingerprint)
        modelBadge = try c.decodeIfPresent(String.self, forKey: .modelBadge)
        workspacePath = try c.decodeIfPresent(String.self, forKey: .workspacePath)
    }

    public var isChat: Bool {
        if isYouTube || isScreenshot { return false }
        let method = captureMethod.lowercased()
        let src = sourceAppName.lowercased()
        return method == "quick chat"
            || src == "quick chat"
            || src == "scratchpad"
    }

    public var isYouTube: Bool {
        let method = captureMethod.lowercased()
        let src = sourceAppName.lowercased()
        let prev = preview.lowercased()
        return method.contains("youtube")
            || src.hasPrefix("youtube")
            || src.contains("youtube ·")
            || prev.contains("youtube.com/watch")
            || prev.contains("youtu.be/")
    }

    public var isScreenshot: Bool {
        if hasImage { return true }
        let method = captureMethod.lowercased()
        let src = sourceAppName.lowercased()
        return method.contains("vision") || method.contains("screenshot") || src == "snapshot"
    }

    public var isTranscript: Bool {
        if isYouTube { return true }
        let method = captureMethod.lowercased()
        let src = sourceAppName.lowercased()
        if method.contains("transcript") || method.contains("subtitle") || method.contains("srt") || method.contains("vtt") || method.contains("file") {
            return true
        }
        if src.hasSuffix(".srt") || src.hasSuffix(".vtt") || src.hasSuffix(".txt") || src.hasSuffix(".md") {
            return true
        }
        return wordCount >= 600
    }

    public func matches(_ filter: PrismSessionFilter) -> Bool {
        switch filter {
        case .all: return true
        case .chat: return isChat
        case .youtube: return isYouTube
        case .transcript: return isTranscript
        case .screenshot: return isScreenshot
        }
    }

    public var audioFileURL: URL? {
        guard let audioFilePath, !audioFilePath.isEmpty else { return nil }
        let url = URL(fileURLWithPath: audioFilePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public var shortAgeLabel: String {
        let secs = max(0, Int(Date().timeIntervalSince(updatedAt)))
        if secs < 60 { return "now" }
        let mins = secs / 60
        if mins < 60 { return "\(mins)m" }
        let hrs = mins / 60
        if hrs < 24 { return "\(hrs)h" }
        return "\(hrs / 24)d"
    }
}

public extension PrismProfile {
    /// Returns a copy safe to persist in `sessions/<id>.json` with any inline secret `apiKey` stripped.
    func sanitizedForSessionStorage() -> PrismProfile {
        var copy = self
        copy.apiKey = ""
        return copy
    }
}

/// Full session document stored lazily in `sessions/<id>.json`.
public struct PrismSessionRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var sourceAppName: String
    public var captureMethod: String
    public var sourceText: String
    public var imageFileName: String?
    public var imagePixelWidth: Double?
    public var imagePixelHeight: Double?
    public var turns: [PrismStoredTurn]
    public var memory: PrismItemMemory
    public var systemContext: PrismSystemContext?
    public var audioFilePath: String?
    public var selectedTier: PrismTier
    public var chatMode: PrismChatMode?
    public var profileOverride: PrismProfile?
    public var workspacePath: String?
    public let createdAt: Date
    public var updatedAt: Date
    public var isPinned: Bool
    public var isTickerDraft: Bool

    public init(
        id: UUID = UUID(),
        title: String,
        sourceAppName: String,
        captureMethod: String,
        sourceText: String,
        imageFileName: String? = nil,
        imagePixelWidth: Double? = nil,
        imagePixelHeight: Double? = nil,
        turns: [PrismStoredTurn] = [],
        memory: PrismItemMemory = PrismItemMemory(),
        systemContext: PrismSystemContext? = nil,
        audioFilePath: String? = nil,
        selectedTier: PrismTier = .quickSummary,
        chatMode: PrismChatMode? = nil,
        profileOverride: PrismProfile? = nil,
        workspacePath: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isPinned: Bool = false,
        isTickerDraft: Bool = false
    ) {
        self.id = id
        self.title = title
        self.sourceAppName = sourceAppName
        self.captureMethod = captureMethod
        self.sourceText = sourceText
        self.imageFileName = imageFileName
        self.imagePixelWidth = imagePixelWidth
        self.imagePixelHeight = imagePixelHeight
        self.turns = turns
        self.memory = memory
        self.systemContext = systemContext
        self.audioFilePath = audioFilePath
        self.selectedTier = selectedTier
        self.chatMode = chatMode
        self.profileOverride = profileOverride?.sanitizedForSessionStorage()
        self.workspacePath = workspacePath
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.isTickerDraft = isTickerDraft
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, sourceAppName, captureMethod, sourceText
        case imageFileName, imagePixelWidth, imagePixelHeight
        case turns, memory, systemContext, audioFilePath
        case selectedTier, chatMode, profileOverride, workspacePath, createdAt, updatedAt, isPinned, isTickerDraft
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        sourceAppName = try c.decode(String.self, forKey: .sourceAppName)
        captureMethod = try c.decodeIfPresent(String.self, forKey: .captureMethod) ?? ""
        sourceText = try c.decodeIfPresent(String.self, forKey: .sourceText) ?? ""
        imageFileName = try c.decodeIfPresent(String.self, forKey: .imageFileName)
        imagePixelWidth = try c.decodeIfPresent(Double.self, forKey: .imagePixelWidth)
        imagePixelHeight = try c.decodeIfPresent(Double.self, forKey: .imagePixelHeight)
        turns = try c.decodeIfPresent([PrismStoredTurn].self, forKey: .turns) ?? []
        memory = try c.decodeIfPresent(PrismItemMemory.self, forKey: .memory) ?? PrismItemMemory()
        systemContext = try c.decodeIfPresent(PrismSystemContext.self, forKey: .systemContext)
        audioFilePath = try c.decodeIfPresent(String.self, forKey: .audioFilePath)
        selectedTier = try c.decodeIfPresent(PrismTier.self, forKey: .selectedTier) ?? .quickSummary
        chatMode = try c.decodeIfPresent(PrismChatMode.self, forKey: .chatMode)
        profileOverride = try c.decodeIfPresent(PrismProfile.self, forKey: .profileOverride)?.sanitizedForSessionStorage()
        workspacePath = try c.decodeIfPresent(String.self, forKey: .workspacePath)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        isTickerDraft = try c.decodeIfPresent(Bool.self, forKey: .isTickerDraft) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(sourceAppName, forKey: .sourceAppName)
        try c.encode(captureMethod, forKey: .captureMethod)
        try c.encode(sourceText, forKey: .sourceText)
        try c.encodeIfPresent(imageFileName, forKey: .imageFileName)
        try c.encodeIfPresent(imagePixelWidth, forKey: .imagePixelWidth)
        try c.encodeIfPresent(imagePixelHeight, forKey: .imagePixelHeight)
        try c.encode(turns, forKey: .turns)
        try c.encode(memory, forKey: .memory)
        try c.encodeIfPresent(systemContext, forKey: .systemContext)
        try c.encodeIfPresent(audioFilePath, forKey: .audioFilePath)
        try c.encode(selectedTier, forKey: .selectedTier)
        try c.encodeIfPresent(chatMode, forKey: .chatMode)
        try c.encodeIfPresent(profileOverride?.sanitizedForSessionStorage(), forKey: .profileOverride)
        try c.encodeIfPresent(workspacePath, forKey: .workspacePath)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(isPinned, forKey: .isPinned)
        if isTickerDraft {
            try c.encode(true, forKey: .isTickerDraft)
        }
    }

    public func makeSummary(contentFingerprint: String? = nil) -> PrismSessionSummary {
        let firstAnswer = turns.first(where: { !$0.markdown.isEmpty })?.markdown ?? ""
        let previewSource = !memory.summary.isEmpty
            ? memory.summary
            : (!firstAnswer.isEmpty ? firstAnswer : sourceText)
        let compactPreview = previewSource
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let computedWordCount = sourceText.split(whereSeparator: \.isWhitespace).count

        return PrismSessionSummary(
            id: id,
            title: title,
            sourceAppName: sourceAppName,
            captureMethod: captureMethod,
            wordCount: computedWordCount,
            preview: String(compactPreview.prefix(150)),
            createdAt: createdAt,
            updatedAt: updatedAt,
            turnCount: turns.count,
            hasImage: imageFileName != nil,
            hasVisual: turns.contains(where: { $0.visualArtifact != nil }),
            audioFilePath: audioFilePath,
            memorySummary: memory.summary,
            memoryNoteCount: memory.noteCount,
            systemContextName: systemContext?.shortLabel,
            isPinned: isPinned,
            contentFingerprint: contentFingerprint,
            modelBadge: profileOverride?.badgeLabel,
            workspacePath: workspacePath
        )
    }

    /// Extracts the real video title when `sourceText` was formatted by `PrismYouTubeTranscriptFetcher`
    /// (`# <Video Title>\nChannel: ...`). Keeps saved YouTube videos recognizable in history.
    public static func extractYouTubeTitle(from sourceText: String) -> String? {
        let lines = sourceText.components(separatedBy: .newlines).prefix(6)
        guard let first = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              first.hasPrefix("# ") else {
            return nil
        }
        let hasYouTubeMeta = lines.contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasPrefix("URL: https://www.youtube.com/watch") || trimmed.hasPrefix("Channel:")
        }
        guard hasYouTubeMeta else { return nil }
        let cleaned = String(first.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 3 else { return nil }
        if cleaned.count > 68 {
            return String(cleaned.prefix(66)).trimmingCharacters(in: .whitespaces) + "…"
        }
        return cleaned
    }

    public static func deriveTitle(
        sourceText: String,
        firstMarkdown: String = "",
        sourceAppName: String,
        hasImage: Bool
    ) -> String {
        // Always prefer the real YouTube video title when present in the transcript header
        if let ytTitle = extractYouTubeTitle(from: sourceText) {
            return ytTitle
        }
        // Try first clean TL;DR or non-empty line
        let candidate = !firstMarkdown.isEmpty ? firstMarkdown : sourceText
        let lines = candidate.components(separatedBy: .newlines)
        for rawLine in lines {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            line = line.replacingOccurrences(of: "**TL;DR:**", with: "")
            line = line.replacingOccurrences(of: "TL;DR:", with: "")
            line = line.replacingOccurrences(of: "**", with: "")
            line = line.replacingOccurrences(of: "## ", with: "")
            line = line.replacingOccurrences(of: "# ", with: "")
            line = line.trimmingCharacters(in: CharacterSet(charactersIn: " -•*"))
            if line.count >= 4 {
                if line.count > 58 {
                    return String(line.prefix(56)).trimmingCharacters(in: .whitespaces) + "…"
                }
                return line
            }
        }
        return hasImage ? "Vision Capture · \(sourceAppName)" : "Prism Note · \(sourceAppName)"
    }
}

// MARK: - Scalable 2-Tier Disk Store (`index.json` + lazy `sessions/<id>.json` + `images/<id>.png`)

@MainActor
@Observable
public final class PrismSessionStore {
    public static let shared = PrismSessionStore()

    public nonisolated static let maxIndexedSessions = 500
    public nonisolated static let maxRecentSystemContexts = 8
    private static let recentSystemsKey = "minibox.prism.recentSystemContexts"

    public private(set) var index: [PrismSessionSummary] = []
    public private(set) var recentSystemContexts: [PrismSystemContext] = []

    public let rootDirectory: URL
    private let defaults: UserDefaults

    public nonisolated static var defaultRootDirectory: URL {
        // Never allow unit test runs (`swift test` / `xctest`) to pollute the user's real Prism history!
        let env = ProcessInfo.processInfo.environment
        let procName = ProcessInfo.processInfo.processName.lowercased()
        let isRunningTests = env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
            || procName.contains("xctest")
            || procName.contains("testing-helper")
            || procName.hasSuffix("packagetests")
        if isRunningTests {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("minibox-prism-tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        }

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("MiniBox", isDirectory: true)
            .appendingPathComponent("Prism", isDirectory: true)
    }

    private var indexURL: URL { rootDirectory.appendingPathComponent("index.json", isDirectory: false) }
    private var sessionsDirectory: URL { rootDirectory.appendingPathComponent("sessions", isDirectory: true) }
    private var imagesDirectory: URL { rootDirectory.appendingPathComponent("images", isDirectory: true) }

    public init(
        rootDirectory: URL = PrismSessionStore.defaultRootDirectory,
        defaults: UserDefaults = .standard
    ) {
        self.rootDirectory = rootDirectory
        self.defaults = defaults
        loadIndex()
        loadRecentSystemContexts()
    }

    public var sortedIndex: [PrismSessionSummary] {
        index.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    public func filteredIndex(
        query: String,
        filter: PrismSessionFilter = .all
    ) -> [PrismSessionSummary] {
        let categoryMatches = filter == .all
            ? sortedIndex
            : sortedIndex.filter { $0.matches(filter) }

        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return categoryMatches }
        return categoryMatches.filter { item in
            item.title.lowercased().contains(q)
                || item.preview.lowercased().contains(q)
                || item.sourceAppName.lowercased().contains(q)
                || item.captureMethod.lowercased().contains(q)
                || item.memorySummary.lowercased().contains(q)
                || (item.systemContextName?.lowercased().contains(q) ?? false)
                || (item.modelBadge?.lowercased().contains(q) ?? false)
                || (item.workspacePath?.lowercased().contains(q) ?? false)
        }
    }

    public func count(for filter: PrismSessionFilter) -> Int {
        if filter == .all { return index.count }
        return index.reduce(0) { $0 + ($1.matches(filter) ? 1 : 0) }
    }

    /// Finds the newest completed cached session matching the deterministic content fingerprint in O(N) over `sortedIndex`.
    public func findCachedSession(
        sourceText: String,
        imagePNGData: Data? = nil,
        systemContextID: String? = nil
    ) -> PrismSessionSummary? {
        let fingerprint = PrismContentFingerprint.make(
            sourceText: sourceText,
            imagePNGData: imagePNGData,
            systemContextID: systemContextID
        )
        guard !fingerprint.isEmpty else { return nil }
        return sortedIndex.first { summary in
            summary.turnCount > 0 && summary.contentFingerprint == fingerprint
        }
    }

    /// Saves a session document lazily to `sessions/<id>.json` (and PNG image to `images/<id>.png`)
    /// and updates the lightweight `index.json`. Returns `true` only when the session file was written to disk.
    @discardableResult
    public func saveSession(_ record: PrismSessionRecord, imagePNGData: Data? = nil) -> Bool {
        ensureDirectories()

        var recordToSave = record
        if let png = imagePNGData, !png.isEmpty {
            let fileName = "\(record.id.uuidString).png"
            let imageURL = imagesDirectory.appendingPathComponent(fileName, isDirectory: false)
            if !FileManager.default.fileExists(atPath: imageURL.path) {
                try? png.write(to: imageURL, options: .atomic)
            }
            recordToSave.imageFileName = fileName
        }

        let sessionURL = sessionsDirectory.appendingPathComponent("\(recordToSave.id.uuidString).json", isDirectory: false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let wroteSessionFile: Bool
        do {
            let data = try encoder.encode(recordToSave)
            try data.write(to: sessionURL, options: .atomic)
            wroteSessionFile = true
        } catch {
            wroteSessionFile = false
        }
        guard wroteSessionFile else { return false }

        let summary = recordToSave.makeSummary(
            contentFingerprint: resolvedFingerprint(for: recordToSave, imagePNGData: imagePNGData)
        )
        if let idx = index.firstIndex(where: { $0.id == recordToSave.id }) {
            index[idx] = summary
        } else {
            index.insert(summary, at: 0)
        }

        // Prune oldest non-pinned sessions cleanly if we ever exceed cap
        if index.count > Self.maxIndexedSessions {
            let overflow = sortedIndex.filter { !$0.isPinned }.dropFirst(Self.maxIndexedSessions - index.filter(\.isPinned).count)
            for old in overflow {
                deleteSessionFilesOnly(id: old.id)
                index.removeAll(where: { $0.id == old.id })
            }
        }

        persistIndex()
        MiniBoxCalmRadar.shared.notifyChanged()
        return true
    }

    /// Restores a previously deleted session record (and optional screenshot PNG) back to disk and index.
    public func restoreSession(_ record: PrismSessionRecord, imagePNGData: Data? = nil) {
        ensureDirectories()

        var recordToRestore = record
        if let png = imagePNGData, !png.isEmpty {
            let fileName = record.imageFileName ?? "\(record.id.uuidString).png"
            let imageURL = imagesDirectory.appendingPathComponent(fileName, isDirectory: false)
            try? png.write(to: imageURL, options: .atomic)
            recordToRestore.imageFileName = fileName
        }

        let sessionURL = sessionsDirectory.appendingPathComponent("\(recordToRestore.id.uuidString).json", isDirectory: false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(recordToRestore) {
            try? data.write(to: sessionURL, options: .atomic)
        }

        let summary = recordToRestore.makeSummary(
            contentFingerprint: resolvedFingerprint(for: recordToRestore, imagePNGData: imagePNGData)
        )
        if let idx = index.firstIndex(where: { $0.id == recordToRestore.id }) {
            index[idx] = summary
        } else {
            index.append(summary)
        }
        index.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.updatedAt > rhs.updatedAt
        }

        persistIndex()
        MiniBoxCalmRadar.shared.notifyChanged()
    }

    /// Lazy-loads the full session record and optional screenshot PNG only when selected.
    public func loadSession(id: UUID) -> (record: PrismSessionRecord, imagePNGData: Data?)? {
        let sessionURL = sessionsDirectory.appendingPathComponent("\(id.uuidString).json", isDirectory: false)
        guard let data = try? Data(contentsOf: sessionURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let record = try? decoder.decode(PrismSessionRecord.self, from: data) else {
            return nil
        }

        var pngData: Data? = nil
        if let imageFileName = record.imageFileName {
            let imgURL = imagesDirectory.appendingPathComponent(imageFileName, isDirectory: false)
            pngData = try? Data(contentsOf: imgURL)
        }
        return (record, pngData)
    }

    public func togglePin(id: UUID) {
        if let loaded = loadSession(id: id) {
            var updated = loaded.record
            updated.isPinned.toggle()
            saveSession(updated)
            return
        }
        if let idx = index.firstIndex(where: { $0.id == id }) {
            index[idx].isPinned.toggle()
            persistIndex()
            MiniBoxCalmRadar.shared.notifyChanged()
        }
    }

    public func deleteSession(id: UUID) {
        deleteSessionFilesOnly(id: id)
        index.removeAll(where: { $0.id == id })
        persistIndex()
        MiniBoxCalmRadar.shared.notifyChanged()
    }

    public func clearUnpinned() {
        let toRemove = index.filter { !$0.isPinned }
        for item in toRemove {
            deleteSessionFilesOnly(id: item.id)
        }
        index.removeAll(where: { !$0.isPinned })
        persistIndex()
        MiniBoxCalmRadar.shared.notifyChanged()
    }

    /// Remembers a recently loaded system file or custom system context for 1-click reuse across items.
    public func rememberSystemContext(_ context: PrismSystemContext) {
        var updated = recentSystemContexts.filter { $0.id != context.id }
        updated.insert(context, at: 0)
        if updated.count > Self.maxRecentSystemContexts {
            updated = Array(updated.prefix(Self.maxRecentSystemContexts))
        }
        recentSystemContexts = updated
        if let encoded = try? JSONEncoder().encode(recentSystemContexts) {
            defaults.set(encoded, forKey: Self.recentSystemsKey)
        }
    }

    public func removeRecentSystemContext(id: String) {
        recentSystemContexts.removeAll(where: { $0.id == id })
        if let encoded = try? JSONEncoder().encode(recentSystemContexts) {
            defaults.set(encoded, forKey: Self.recentSystemsKey)
        }
    }

    /// Records a standalone AudioBrief (e.g. from `⌘⇧L`) into unified Prism session history
    /// so the user can later open it in Prism to inspect, ask questions, or draw diagrams!
    @discardableResult
    public func recordAudioBriefSession(
        originalText: String,
        sourceAppName: String,
        spokenScript: String,
        audioFilePath: String?,
        languageBadge: String
    ) -> PrismSessionRecord {
        let title = PrismSessionRecord.deriveTitle(
            sourceText: originalText,
            firstMarkdown: spokenScript,
            sourceAppName: sourceAppName,
            hasImage: false
        )
        let turn = PrismStoredTurn(
            prompt: "Audio Brief (\(languageBadge))",
            displayPrompt: "Audio Brief · \(languageBadge)",
            markdown: spokenScript,
            metrics: "AudioBrief · \(languageBadge)",
            tier: .quickSummary
        )
        let memory = PrismItemMemory(summary: spokenScript, notes: [])
        let record = PrismSessionRecord(
            title: title,
            sourceAppName: sourceAppName,
            captureMethod: "Audio Brief",
            sourceText: originalText,
            turns: [turn],
            memory: memory,
            audioFilePath: audioFilePath,
            selectedTier: .quickSummary
        )
        saveSession(record)
        return record
    }

    /// Records a silent Ticker Stream distillation (`⌃⇧T`) into Prism history so videos,
    /// transcripts, and notes streamed to the Ticker HUD are never lost and can be reopened in Prism.
    @discardableResult
    public func recordTickerStreamSession(
        originalText: String,
        sourceAppName: String,
        captureMethod: String,
        headline: String,
        details: String,
        channel: String,
        ttlMinutes: Int
    ) -> PrismSessionRecord {
        let derivedTitle = PrismSessionRecord.extractYouTubeTitle(from: originalText)
            ?? (headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? PrismSessionRecord.deriveTitle(sourceText: originalText, sourceAppName: sourceAppName, hasImage: false)
                : headline)
        let formattedMarkdown = """
        **\(headline)**

        \(details)
        """
        let turn = PrismStoredTurn(
            prompt: "Distill for Ticker Stream (#\(channel) · \(ttlMinutes)m)",
            displayPrompt: "Ticker Stream · #\(channel)",
            markdown: formattedMarkdown,
            metrics: "Ticker Stream · \(ttlMinutes)m",
            tier: .quickSummary
        )
        let memory = PrismItemMemory(summary: headline, notes: [])
        let record = PrismSessionRecord(
            title: derivedTitle,
            sourceAppName: sourceAppName,
            captureMethod: captureMethod,
            sourceText: originalText,
            turns: [turn],
            memory: memory,
            selectedTier: .quickSummary
        )
        saveSession(record)
        return record
    }

    public func attachAudioFile(_ url: URL, toSessionID id: UUID) {
        if let loaded = loadSession(id: id) {
            var updated = loaded.record
            updated.audioFilePath = url.path
            updated.updatedAt = Date()
            saveSession(updated)
        }
    }

    // MARK: - Persistence Internals

    private func ensureDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: sessionsDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
    }

    private func deleteSessionFilesOnly(id: UUID) {
        let sessionURL = sessionsDirectory.appendingPathComponent("\(id.uuidString).json", isDirectory: false)
        let imageURL = imagesDirectory.appendingPathComponent("\(id.uuidString).png", isDirectory: false)
        try? FileManager.default.removeItem(at: sessionURL)
        try? FileManager.default.removeItem(at: imageURL)
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL) else {
            index = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if var decoded = try? decoder.decode([PrismSessionSummary].self, from: data) {
            // One-time lightweight metadata backfill for older index entries missing captureMethod / wordCount
            var didBackfill = false
            for i in decoded.indices where decoded[i].captureMethod.isEmpty {
                let sessionURL = sessionsDirectory.appendingPathComponent("\(decoded[i].id.uuidString).json", isDirectory: false)
                if let sessionData = try? Data(contentsOf: sessionURL),
                   let record = try? decoder.decode(PrismSessionRecord.self, from: sessionData) {
                    decoded[i].captureMethod = record.captureMethod
                    decoded[i].wordCount = record.sourceText.split(whereSeparator: \.isWhitespace).count
                    if let ytTitle = PrismSessionRecord.extractYouTubeTitle(from: record.sourceText) {
                        decoded[i].title = ytTitle
                    }
                    didBackfill = true
                }
            }
            index = decoded
            if didBackfill {
                persistIndex()
            }
        } else {
            index = []
        }
    }

    private func persistIndex() {
        ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(index) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func resolvedFingerprint(for record: PrismSessionRecord, imagePNGData: Data?) -> String? {
        let hasCompletedValidTurn = record.turns.contains { turn in
            turn.error == nil && !turn.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard hasCompletedValidTurn else { return nil }
        let effectiveImageData: Data?
        if let png = imagePNGData, !png.isEmpty {
            effectiveImageData = png
        } else if let fileName = record.imageFileName {
            let url = imagesDirectory.appendingPathComponent(fileName, isDirectory: false)
            effectiveImageData = try? Data(contentsOf: url)
        } else {
            effectiveImageData = nil
        }
        let fp = PrismContentFingerprint.make(
            sourceText: record.sourceText,
            imagePNGData: effectiveImageData,
            systemContextID: record.systemContext?.id
        )
        return fp.isEmpty ? nil : fp
    }

    private func loadRecentSystemContexts() {
        guard let data = defaults.data(forKey: Self.recentSystemsKey),
              let decoded = try? JSONDecoder().decode([PrismSystemContext].self, from: data) else {
            recentSystemContexts = []
            return
        }
        recentSystemContexts = decoded
    }
}

// MARK: - Persistent Spatial Stage Plan Cache

/// Disk-backed cache of recent `PrismStagePlan` payloads keyed by deterministic `PrismContentFingerprint`,
/// so reopening Spatial Stage (`⌥⇧E`) on the same text, screenshot, or YouTube transcript renders in 0ms.
@MainActor
public final class PrismStagePlanCache {
    public static let shared = PrismStagePlanCache()
    public nonisolated static let maxEntries = 64

    private struct Entry: Codable, Sendable {
        let plan: PrismStagePlan
        let updatedAt: Date
    }

    public let fileURL: URL
    private var entries: [String: Entry] = [:]

    public init(
        fileURL: URL = PrismSessionStore.defaultRootDirectory
            .appendingPathComponent("stage-plan-cache.json", isDirectory: false)
    ) {
        self.fileURL = fileURL
        load()
    }

    public func plan(forKey key: String) -> PrismStagePlan? {
        guard !key.isEmpty else { return nil }
        return entries[key]?.plan
    }

    public func store(_ plan: PrismStagePlan, forKey key: String) {
        guard !key.isEmpty else { return }
        entries[key] = Entry(plan: plan, updatedAt: Date())
        if entries.count > Self.maxEntries {
            let keepKeys = Set(
                entries
                    .sorted { $0.value.updatedAt > $1.value.updatedAt }
                    .prefix(Self.maxEntries)
                    .map(\.key)
            )
            entries = entries.filter { keepKeys.contains($0.key) }
        }
        persist()
    }

    public func remove(forKey key: String) {
        guard !key.isEmpty, entries.removeValue(forKey: key) != nil else { return }
        persist()
    }

    public func clear() {
        entries.removeAll()
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else {
            entries = [:]
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        entries = (try? decoder.decode([String: Entry].self, from: data)) ?? [:]
    }

    private func persist() {
        let parent = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
