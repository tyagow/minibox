import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import MiniBoxCore
import NaturalLanguage
import Observation
import SwiftUI

// MARK: - Brand Accent & Scoped Preference Keys (Rule R06)

public enum AudioBriefTheme {
    /// Warm Amber — AudioBrief's signature accent color.
    public static let accent = Color(red: 0.96, green: 0.62, blue: 0.12)
    public static let accentDeep = Color(red: 0.82, green: 0.47, blue: 0.07)
}

public enum AudioBriefDefaultsKey {
    public static let endpointURL = "minibox.audiobrief.endpointURL"
    public static let voiceIdentifier = "minibox.audiobrief.voiceIdentifier"
    public static let voiceProvider = "minibox.audiobrief.voiceProvider"
    public static let languageMode = "minibox.audiobrief.languageMode"
    public static let edgeVoicePTBR = "minibox.audiobrief.edgeVoicePTBR"
    public static let edgeVoiceENUS = "minibox.audiobrief.edgeVoiceENUS"
    public static let openAIVoicePTBR = "minibox.audiobrief.openAIVoicePTBR"
    public static let openAIVoiceENUS = "minibox.audiobrief.openAIVoiceENUS"
    public static let openAIModel = "minibox.audiobrief.openAIModel"
    public static let openAIAPIKey = "minibox.audiobrief.openAIAPIKey"
    public static let macVoicePTBR = "minibox.audiobrief.macVoicePTBR"
    public static let macVoiceENUS = "minibox.audiobrief.macVoiceENUS"
    public static let rate = "minibox.audiobrief.rate"
    public static let targetSeconds = "minibox.audiobrief.targetSeconds"
    public static let history = "minibox.audiobrief.history"
}

// MARK: - Voice Providers, Output Language Mode & Curated Neural Voices

public enum AudioBriefVoiceProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case edgeNeural = "edge_neural"
    case openAI = "openai_tts"
    case macOSNative = "macos_native"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .edgeNeural: return "Edge Neural"
        case .openAI: return "OpenAI TTS"
        case .macOSNative: return "macOS Offline"
        }
    }

    public var shortBadge: String {
        switch self {
        case .edgeNeural: return "Edge Neural"
        case .openAI: return "OpenAI"
        case .macOSNative: return "macOS"
        }
    }

    public var subtitle: String {
        switch self {
        case .edgeNeural:
            return "Free Microsoft neural voices (Thalita & Andrew from animated-tour) — zero API key."
        case .openAI:
            return "OpenAI studio neural voices (marin, nova, cedar from Praxis) — uses your OpenAI API key."
        case .macOSNative:
            return "100% offline Apple AVSpeechSynthesizer — instant start with no network."
        }
    }
}

public enum AudioBriefLanguageMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto = "auto"
    case portugueseBR = "pt-BR"
    case englishUS = "en-US"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .portugueseBR: return "Português (BR)"
        case .englishUS: return "English (US)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .auto: return "Auto"
        case .portugueseBR: return "PT-BR"
        case .englishUS: return "EN"
        }
    }

    public var next: AudioBriefLanguageMode {
        switch self {
        case .auto: return .portugueseBR
        case .portugueseBR: return .englishUS
        case .englishUS: return .auto
        }
    }

    /// Resolves the spoken BCP-47 language code: returns the forced locale when `.portugueseBR` / `.englishUS`,
    /// or auto-detects from `text` when `.auto`.
    public func resolveLanguageCode(for text: String) -> String {
        switch self {
        case .auto:
            return AudioBriefLanguageDetector.detectLanguageCode(for: text)
        case .portugueseBR:
            return "pt-BR"
        case .englishUS:
            return "en-US"
        }
    }
}

public struct NeuralVoicePreset: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let detail: String
    public let languageCode: String

    public init(id: String, name: String, detail: String, languageCode: String) {
        self.id = id
        self.name = name
        self.detail = detail
        self.languageCode = languageCode
    }

    public var displayLabel: String {
        "\(name) · \(detail)"
    }
}

public enum AudioBriefVoiceCatalog {
    /// Curated Microsoft Edge Neural voices for Brazilian Portuguese (verified live via edge-tts).
    public static let edgePTBR: [NeuralVoicePreset] = [
        NeuralVoicePreset(
            id: "pt-BR-ThalitaMultilingualNeural",
            name: "Thalita Multilingual",
            detail: "Natural & warm (Default)",
            languageCode: "pt-BR"
        ),
        NeuralVoicePreset(
            id: "pt-BR-AntonioNeural",
            name: "Antonio Neural",
            detail: "Male · Clear & direct",
            languageCode: "pt-BR"
        ),
        NeuralVoicePreset(
            id: "pt-BR-FranciscaNeural",
            name: "Francisca Neural",
            detail: "Female · Classic BR",
            languageCode: "pt-BR"
        )
    ]

    /// Curated Microsoft Edge Neural voices for English (verified live via edge-tts).
    public static let edgeENUS: [NeuralVoicePreset] = [
        NeuralVoicePreset(
            id: "en-US-AndrewMultilingualNeural",
            name: "Andrew Multilingual",
            detail: "Natural & crisp (Default)",
            languageCode: "en-US"
        ),
        NeuralVoicePreset(
            id: "en-US-AvaMultilingualNeural",
            name: "Ava Multilingual",
            detail: "Female · Warm & clear",
            languageCode: "en-US"
        ),
        NeuralVoicePreset(
            id: "en-US-BrianMultilingualNeural",
            name: "Brian Multilingual",
            detail: "Male · Studio narrator",
            languageCode: "en-US"
        ),
        NeuralVoicePreset(
            id: "en-US-EmmaMultilingualNeural",
            name: "Emma Multilingual",
            detail: "Female · Bright & crisp",
            languageCode: "en-US"
        ),
        NeuralVoicePreset(
            id: "en-US-AriaNeural",
            name: "Aria Neural",
            detail: "Female · Briefing news",
            languageCode: "en-US"
        ),
        NeuralVoicePreset(
            id: "en-US-GuyNeural",
            name: "Guy Neural",
            detail: "Male · Briefing news",
            languageCode: "en-US"
        )
    ]

    /// Curated OpenAI TTS voices (matching Praxis `voice.py` & `voice-companion`).
    public static let openAIVoices: [NeuralVoicePreset] = [
        NeuralVoicePreset(id: "marin", name: "Marin", detail: "Calm & articulate", languageCode: "multi"),
        NeuralVoicePreset(id: "nova", name: "Nova", detail: "Warm & bright (Praxis)", languageCode: "multi"),
        NeuralVoicePreset(id: "cedar", name: "Cedar", detail: "Grounded & clear", languageCode: "multi"),
        NeuralVoicePreset(id: "coral", name: "Coral", detail: "Conversational", languageCode: "multi"),
        NeuralVoicePreset(id: "alloy", name: "Alloy", detail: "Balanced & neutral", languageCode: "multi"),
        NeuralVoicePreset(id: "onyx", name: "Onyx", detail: "Deep & executive", languageCode: "multi"),
        NeuralVoicePreset(id: "shimmer", name: "Shimmer", detail: "Soft & expressive", languageCode: "multi"),
        NeuralVoicePreset(id: "echo", name: "Echo", detail: "Crisp & direct", languageCode: "multi"),
        NeuralVoicePreset(id: "fable", name: "Fable", detail: "Narrative tone", languageCode: "multi")
    ]

    public static let openAIModels: [String] = [
        "gpt-4o-mini-tts",
        "tts-1",
        "tts-1-hd"
    ]

    public static func displayName(forVoiceID id: String, provider: AudioBriefVoiceProvider) -> String {
        switch provider {
        case .edgeNeural:
            if let found = (edgePTBR + edgeENUS).first(where: { $0.id == id }) {
                return found.name
            }
            return id
        case .openAI:
            if let found = openAIVoices.first(where: { $0.id == id }) {
                return found.name
            }
            return id.capitalized
        case .macOSNative:
            return id.isEmpty ? "Auto macOS" : id
        }
    }
}

// MARK: - Presets

public enum AudioBriefLengthPreset: Int, CaseIterable, Identifiable, Codable, Sendable {
    case quick = 20
    case standard = 30
    case detailed = 45

    public var id: Int { rawValue }

    public var label: String {
        "\(rawValue)s"
    }

    public var title: String {
        switch self {
        case .quick: return "Quick · 20s"
        case .standard: return "Standard · 30s"
        case .detailed: return "Detailed · 45s"
        }
    }

    public var wordRange: ClosedRange<Int> {
        switch self {
        case .quick: return 45...65
        case .standard: return 60...95
        case .detailed: return 100...135
        }
    }

    public static func nearest(to seconds: Int) -> AudioBriefLengthPreset {
        if seconds <= 24 { return .quick }
        if seconds >= 38 { return .detailed }
        return .standard
    }
}

public enum AudioBriefSpeedPreset: Double, CaseIterable, Identifiable, Sendable {
    case normal = 1.0
    case brisk = 1.2
    case fast = 1.4

    public var id: Double { rawValue }

    public var label: String {
        switch self {
        case .normal: return "1.0×"
        case .brisk: return "1.2×"
        case .fast: return "1.4×"
        }
    }

    /// Maps logical playback multiplier to `AVSpeechUtterance.rate` (default natural pace = 0.52).
    public var speechRate: Float {
        switch self {
        case .normal: return 0.52
        case .brisk: return 0.58
        case .fast: return 0.64
        }
    }

    /// Playback speed multiplier for `AVAudioPlayer.rate`.
    public var audioPlayerMultiplier: Float {
        Float(rawValue)
    }

    public var next: AudioBriefSpeedPreset {
        switch self {
        case .normal: return .brisk
        case .brisk: return .fast
        case .fast: return .normal
        }
    }

    public static func nearest(forRate rate: Float) -> AudioBriefSpeedPreset {
        if rate < 0.55 { return .normal }
        if rate < 0.61 { return .brisk }
        return .fast
    }
}

// MARK: - Core Data Models

public struct AudioBriefInput: Equatable, Sendable {
    public let text: String
    public let sourceAppName: String
    public let captureMethod: String

    public init(text: String, sourceAppName: String, captureMethod: String) {
        self.text = text
        self.sourceAppName = sourceAppName
        self.captureMethod = captureMethod
    }

    public var wordCount: Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    public var charCount: Int {
        text.count
    }
}

public struct AudioBriefRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let sourceAppName: String
    public let sourcePreview: String
    public let originalText: String
    public let script: String
    public let languageCode: String
    public let estimatedSeconds: Int
    public let usedFallback: Bool
    public let modelLabel: String?
    public var audioFilePath: String?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        sourceAppName: String,
        sourcePreview: String? = nil,
        originalText: String,
        script: String,
        languageCode: String,
        estimatedSeconds: Int,
        usedFallback: Bool = false,
        modelLabel: String? = nil,
        audioFilePath: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.sourceAppName = sourceAppName
        let trimmed = originalText.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourcePreview = sourcePreview ?? String(trimmed.prefix(140))
        self.originalText = originalText
        self.script = script
        self.languageCode = languageCode
        self.estimatedSeconds = estimatedSeconds
        self.usedFallback = usedFallback
        self.modelLabel = modelLabel
        self.audioFilePath = audioFilePath
    }

    public var audioFileURL: URL? {
        guard let audioFilePath, !audioFilePath.isEmpty else { return nil }
        let url = URL(fileURLWithPath: audioFilePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public var languageBadge: String {
        AudioBriefLanguageDetector.displayBadge(for: languageCode)
    }

    public var wordCount: Int {
        script.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }
}

// MARK: - Scoped Persistent Config & History Store

@MainActor
@Observable
public final class AudioBriefConfigStore {
    public static let shared = AudioBriefConfigStore()

    public nonisolated static let defaultEndpointURL = "http://127.0.0.1:8000/v1"
    public nonisolated static let defaultVoiceProvider: AudioBriefVoiceProvider = .edgeNeural
    public nonisolated static let defaultLanguageMode: AudioBriefLanguageMode = .auto
    public nonisolated static let defaultEdgeVoicePTBR = "pt-BR-ThalitaMultilingualNeural"
    public nonisolated static let defaultEdgeVoiceENUS = "en-US-AndrewMultilingualNeural"
    public nonisolated static let defaultOpenAIVoicePTBR = "marin"
    public nonisolated static let defaultOpenAIVoiceENUS = "nova"
    public nonisolated static let defaultOpenAIModel = "gpt-4o-mini-tts"
    public nonisolated static let defaultRate: Float = 0.52
    public nonisolated static let defaultTargetSeconds: Int = 30
    public nonisolated static let maxHistoryCount: Int = 10

    public var endpointURL: String {
        didSet {
            defaults.set(endpointURL, forKey: AudioBriefDefaultsKey.endpointURL)
        }
    }

    public var voiceProvider: AudioBriefVoiceProvider {
        didSet {
            defaults.set(voiceProvider.rawValue, forKey: AudioBriefDefaultsKey.voiceProvider)
        }
    }

    public var languageMode: AudioBriefLanguageMode {
        didSet {
            defaults.set(languageMode.rawValue, forKey: AudioBriefDefaultsKey.languageMode)
        }
    }

    public var edgeVoicePTBR: String {
        didSet {
            defaults.set(edgeVoicePTBR, forKey: AudioBriefDefaultsKey.edgeVoicePTBR)
        }
    }

    public var edgeVoiceENUS: String {
        didSet {
            defaults.set(edgeVoiceENUS, forKey: AudioBriefDefaultsKey.edgeVoiceENUS)
        }
    }

    public var openAIVoicePTBR: String {
        didSet {
            defaults.set(openAIVoicePTBR, forKey: AudioBriefDefaultsKey.openAIVoicePTBR)
        }
    }

    public var openAIVoiceENUS: String {
        didSet {
            defaults.set(openAIVoiceENUS, forKey: AudioBriefDefaultsKey.openAIVoiceENUS)
        }
    }

    public var openAIModel: String {
        didSet {
            defaults.set(openAIModel, forKey: AudioBriefDefaultsKey.openAIModel)
        }
    }

    public var openAIAPIKey: String {
        didSet {
            defaults.set(openAIAPIKey, forKey: AudioBriefDefaultsKey.openAIAPIKey)
        }
    }

    public var macVoicePTBR: String {
        didSet {
            defaults.set(macVoicePTBR, forKey: AudioBriefDefaultsKey.macVoicePTBR)
        }
    }

    public var macVoiceENUS: String {
        didSet {
            defaults.set(macVoiceENUS, forKey: AudioBriefDefaultsKey.macVoiceENUS)
        }
    }

    /// Backwards-compatible legacy single macOS voice override key.
    public var voiceIdentifier: String {
        didSet {
            defaults.set(voiceIdentifier, forKey: AudioBriefDefaultsKey.voiceIdentifier)
        }
    }

    public var rate: Float {
        didSet {
            let clamped = min(max(rate, 0.35), 0.72)
            if clamped != rate {
                rate = clamped
                return
            }
            defaults.set(clamped, forKey: AudioBriefDefaultsKey.rate)
        }
    }

    public var targetSeconds: Int {
        didSet {
            let clamped = min(max(targetSeconds, 15), 60)
            if clamped != targetSeconds {
                targetSeconds = clamped
                return
            }
            defaults.set(clamped, forKey: AudioBriefDefaultsKey.targetSeconds)
        }
    }

    public var history: [AudioBriefRecord] {
        didSet {
            saveHistory()
        }
    }

    public var lengthPreset: AudioBriefLengthPreset {
        get { AudioBriefLengthPreset.nearest(to: targetSeconds) }
        set { targetSeconds = newValue.rawValue }
    }

    public var speedPreset: AudioBriefSpeedPreset {
        get { AudioBriefSpeedPreset.nearest(forRate: rate) }
        set { rate = newValue.speechRate }
    }

    /// Smooth `AVAudioPlayer.rate` multiplier mapped from `rate` (0.52 → 1.0×, 0.58 → 1.2×, 0.64 → 1.4×).
    public var audioPlaybackRateMultiplier: Float {
        let normalized = 1.0 + ((rate - Self.defaultRate) / 0.06) * 0.2
        return min(max(normalized, 0.7), 1.8)
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let storedEndpoint = defaults.string(forKey: AudioBriefDefaultsKey.endpointURL)
        self.endpointURL = (storedEndpoint?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? storedEndpoint!
            : Self.defaultEndpointURL

        if let rawProvider = defaults.string(forKey: AudioBriefDefaultsKey.voiceProvider),
           let parsedProvider = AudioBriefVoiceProvider(rawValue: rawProvider) {
            self.voiceProvider = parsedProvider
        } else {
            self.voiceProvider = Self.defaultVoiceProvider
        }

        if let rawLang = defaults.string(forKey: AudioBriefDefaultsKey.languageMode),
           let parsedLang = AudioBriefLanguageMode(rawValue: rawLang) {
            self.languageMode = parsedLang
        } else {
            self.languageMode = Self.defaultLanguageMode
        }

        let storedEdgePT = defaults.string(forKey: AudioBriefDefaultsKey.edgeVoicePTBR)
        self.edgeVoicePTBR = (storedEdgePT?.isEmpty == false) ? storedEdgePT! : Self.defaultEdgeVoicePTBR

        let storedEdgeEN = defaults.string(forKey: AudioBriefDefaultsKey.edgeVoiceENUS)
        self.edgeVoiceENUS = (storedEdgeEN?.isEmpty == false) ? storedEdgeEN! : Self.defaultEdgeVoiceENUS

        let storedOAIPT = defaults.string(forKey: AudioBriefDefaultsKey.openAIVoicePTBR)
        self.openAIVoicePTBR = (storedOAIPT?.isEmpty == false) ? storedOAIPT! : Self.defaultOpenAIVoicePTBR

        let storedOAIEN = defaults.string(forKey: AudioBriefDefaultsKey.openAIVoiceENUS)
        self.openAIVoiceENUS = (storedOAIEN?.isEmpty == false) ? storedOAIEN! : Self.defaultOpenAIVoiceENUS

        let storedOAIModel = defaults.string(forKey: AudioBriefDefaultsKey.openAIModel)
        self.openAIModel = (storedOAIModel?.isEmpty == false) ? storedOAIModel! : Self.defaultOpenAIModel

        self.openAIAPIKey = defaults.string(forKey: AudioBriefDefaultsKey.openAIAPIKey) ?? ""

        self.macVoicePTBR = defaults.string(forKey: AudioBriefDefaultsKey.macVoicePTBR) ?? ""
        self.macVoiceENUS = defaults.string(forKey: AudioBriefDefaultsKey.macVoiceENUS) ?? ""
        self.voiceIdentifier = defaults.string(forKey: AudioBriefDefaultsKey.voiceIdentifier) ?? ""

        if defaults.object(forKey: AudioBriefDefaultsKey.rate) != nil {
            let savedRate = defaults.float(forKey: AudioBriefDefaultsKey.rate)
            self.rate = savedRate > 0 ? min(max(savedRate, 0.35), 0.72) : Self.defaultRate
        } else {
            self.rate = Self.defaultRate
        }

        if defaults.object(forKey: AudioBriefDefaultsKey.targetSeconds) != nil {
            let savedSeconds = defaults.integer(forKey: AudioBriefDefaultsKey.targetSeconds)
            self.targetSeconds = savedSeconds > 0 ? min(max(savedSeconds, 15), 60) : Self.defaultTargetSeconds
        } else {
            self.targetSeconds = Self.defaultTargetSeconds
        }

        if let data = defaults.data(forKey: AudioBriefDefaultsKey.history),
           let decoded = try? JSONDecoder().decode([AudioBriefRecord].self, from: data) {
            self.history = Array(decoded.prefix(Self.maxHistoryCount))
        } else {
            self.history = []
        }
    }

    /// Resolves the configured voice ID for a given spoken language (`pt-BR` vs `en-US`) and provider.
    public func resolvedVoiceID(
        for languageCode: String,
        provider: AudioBriefVoiceProvider? = nil
    ) -> String {
        let activeProvider = provider ?? voiceProvider
        let isPortuguese = languageCode.lowercased().hasPrefix("pt")

        switch activeProvider {
        case .edgeNeural:
            return isPortuguese ? edgeVoicePTBR : edgeVoiceENUS
        case .openAI:
            return isPortuguese ? openAIVoicePTBR : openAIVoiceENUS
        case .macOSNative:
            let perLang = isPortuguese ? macVoicePTBR : macVoiceENUS
            if !perLang.isEmpty { return perLang }
            return voiceIdentifier
        }
    }

    /// Returns the AudioBrief OpenAI API key, falling back to MiniBox's shared AI Provider Vault and `OPENAI_API_KEY`.
    public func effectiveOpenAIAPIKey() -> String? {
        MiniBoxAIKeyVault.resolveKey(
            for: .openAI,
            inlineKey: openAIAPIKey,
            defaults: defaults
        )
    }

    public func recordBriefing(_ record: AudioBriefRecord) {
        var updated = history.filter { $0.id != record.id }
        updated.insert(record, at: 0)
        if updated.count > Self.maxHistoryCount {
            updated = Array(updated.prefix(Self.maxHistoryCount))
        }
        history = updated
    }

    public func attachAudioFile(_ fileURL: URL, toRecordID id: UUID) {
        guard let idx = history.firstIndex(where: { $0.id == id }) else { return }
        history[idx].audioFilePath = fileURL.path
    }

    public func removeBriefing(id: UUID) {
        history.removeAll(where: { $0.id == id })
    }

    public func clearHistory() {
        history = []
    }

    public func resetDefaults() {
        endpointURL = Self.defaultEndpointURL
        voiceProvider = Self.defaultVoiceProvider
        languageMode = Self.defaultLanguageMode
        edgeVoicePTBR = Self.defaultEdgeVoicePTBR
        edgeVoiceENUS = Self.defaultEdgeVoiceENUS
        openAIVoicePTBR = Self.defaultOpenAIVoicePTBR
        openAIVoiceENUS = Self.defaultOpenAIVoiceENUS
        openAIModel = Self.defaultOpenAIModel
        macVoicePTBR = ""
        macVoiceENUS = ""
        voiceIdentifier = ""
        rate = Self.defaultRate
        targetSeconds = Self.defaultTargetSeconds
    }

    private func saveHistory() {
        if let encoded = try? JSONEncoder().encode(history) {
            defaults.set(encoded, forKey: AudioBriefDefaultsKey.history)
        }
    }
}

// MARK: - Saved Audio Brief Storage & Clipboard Export

public enum AudioBriefStorage {
    public static var audioFolderURL: URL {
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music", isDirectory: true)
        return music
            .appendingPathComponent("MiniBox", isDirectory: true)
            .appendingPathComponent("AudioBrief", isDirectory: true)
    }

    /// Saves synthesized audio bytes to `~/Music/MiniBox/AudioBrief/audiobrief-<timestamp>-<lang>.mp3`
    /// (or custom folder in tests).
    @discardableResult
    public static func saveAudioData(
        _ data: Data,
        languageCode: String,
        ext: String = "mp3",
        directory: URL? = nil
    ) -> URL? {
        guard !data.isEmpty else { return nil }
        let folder = directory ?? audioFolderURL
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = formatter.string(from: Date())
            let langSlug = languageCode.lowercased().hasPrefix("pt") ? "ptbr" : "en"
            let shortID = UUID().uuidString.prefix(4).lowercased()
            let fileURL = folder.appendingPathComponent("audiobrief-\(stamp)-\(langSlug)-\(shortID).\(ext)")
            try data.write(to: fileURL, options: .atomic)
            return fileURL
        } catch {
            return nil
        }
    }

    /// Copies the audio file URL onto the macOS system clipboard so `⌘V` attaches the real MP3
    /// directly inside Slack, WhatsApp, Discord, Telegram, Messages, Mail, or Finder.
    @MainActor
    @discardableResult
    public static func copyAudioFileToClipboard(_ fileURL: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects([fileURL as NSURL])
    }

    @MainActor
    public static func openAudioFolder() {
        try? FileManager.default.createDirectory(at: audioFolderURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(audioFolderURL)
    }

    @MainActor
    public static func revealInFinder(_ fileURL: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }
}

// MARK: - Pure Speech Sanitizer

public enum AudioBriefSanitizer {
    /// Removes `<think>...</think>` reasoning blocks emitted by local reasoning models.
    public static func stripThinkBlocks(_ input: String) -> String {
        var result = input
        while let start = result.range(of: "<think>", options: .caseInsensitive),
              let end = result.range(of: "</think>", options: .caseInsensitive, range: start.upperBound..<result.endIndex) {
            result.removeSubrange(start.lowerBound..<end.upperBound)
        }
        if let open = result.range(of: "<think>", options: .caseInsensitive),
           result.range(of: "</think>", options: .caseInsensitive) == nil {
            result = String(result[..<open.lowerBound])
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Cleans LLM or raw text into natural spoken prose so TTS never reads markdown symbols,
    /// `<think>` blocks, URLs, or robotic prefixes aloud.
    public static func cleanForSpeech(_ text: String) -> String {
        var s = stripThinkBlocks(text)
        guard !s.isEmpty else { return "" }

        // 1. Remove fenced code blocks
        s = replaceRegex(in: s, pattern: #"```[a-zA-Z0-9_-]*\n?[\s\S]*?```"#, with: " ")
        s = s.replacingOccurrences(of: "```", with: "")

        // 2. Replace markdown images ![alt](url) with alt text, and links [label](url) with label
        s = replaceRegex(in: s, pattern: #"!\[([^\]]*)\]\([^)]+\)"#, with: "$1")
        s = replaceRegex(in: s, pattern: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1")

        // 3. Remove bare URLs (http://, https://, www.)
        s = replaceRegex(in: s, pattern: #"https?://[^\s\)\]>\"']+"#, with: "")
        s = replaceRegex(in: s, pattern: #"\bwww\.[^\s\)\]>\"']+"#, with: "")

        // 4. Strip inline code backticks while preserving the spoken word inside
        s = replaceRegex(in: s, pattern: #"`([^`]+)`"#, with: "$1")
        s = s.replacingOccurrences(of: "`", with: "")

        // 5. Strip bold, italic, and strikethrough markers while keeping the text
        s = replaceRegex(in: s, pattern: #"\*\*([^*]+)\*\*"#, with: "$1")
        s = replaceRegex(in: s, pattern: #"__([^_]+)__"#, with: "$1")
        s = replaceRegex(in: s, pattern: #"~~([^~]+)~~"#, with: "$1")
        s = replaceRegex(in: s, pattern: #"(?<!\w)\*([^*\n]+)\*(?!\w)"#, with: "$1")
        s = replaceRegex(in: s, pattern: #"(?<!\w)_([^_\n]+)_(?!\w)"#, with: "$1")

        // 6. Clean line-level markdown structures
        let rawLines = s.components(separatedBy: .newlines)
        var spokenLines: [String] = []
        for rawLine in rawLines {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if line.range(of: #"^[-*_]{3,}$"#, options: .regularExpression) != nil {
                continue
            }

            line = replaceRegex(in: line, pattern: #"^#{1,6}\s*"#, with: "")
            line = replaceRegex(in: line, pattern: #"^>+\s*"#, with: "")
            line = replaceRegex(in: line, pattern: #"^[-*•▪︎◦]\s+"#, with: "")
            line = replaceRegex(in: line, pattern: #"^\d{1,3}[\.\)]\s+"#, with: "")

            line = line.replacingOccurrences(of: "**", with: "")
            line = line.replacingOccurrences(of: "##", with: "")
            line = line.replacingOccurrences(of: "#", with: "")
            line = line.replacingOccurrences(of: "*", with: "")
            line = line.replacingOccurrences(of: "|", with: " ")

            line = replaceRegex(in: line, pattern: #"\(\s*\)"#, with: "")
            line = replaceRegex(in: line, pattern: #"\[\s*\]"#, with: "")
            line = replaceRegex(in: line, pattern: #"\s{2,}"#, with: " ")
                .trimmingCharacters(in: .whitespaces)

            if !line.isEmpty {
                spokenLines.append(line)
            }
        }

        var joined = ""
        for (idx, line) in spokenLines.enumerated() {
            if idx > 0 {
                if let lastChar = joined.last, ".!?…:;".contains(lastChar) {
                    joined += " "
                } else {
                    joined += ". "
                }
            }
            joined += line
        }

        // 7. Strip robotic summary prefixes at the very beginning
        joined = replaceRegex(
            in: joined,
            pattern: #"^(?:TL;?DR|Summary|Briefing|Resumo|Em resumo)\s*[:\-–—]\s*"#,
            with: "",
            caseInsensitive: true
        )

        // 8. Normalize punctuation spacing and excess whitespace
        joined = replaceRegex(in: joined, pattern: #"\s+([,.;!?])"#, with: "$1")
        joined = replaceRegex(in: joined, pattern: #"\.{2,}"#, with: ".")
        joined = replaceRegex(in: joined, pattern: #"\s+"#, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return joined
    }

    /// Produces a clean, speakable trimmed excerpt when local Splash is unavailable.
    public static func fallbackExcerpt(from text: String, maxWords: Int = 90) -> String {
        let cleaned = cleanForSpeech(text)
        let words = cleaned.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        guard words.count > maxWords else { return cleaned }

        let prefix = words.prefix(maxWords).joined(separator: " ")
        let minBoundary = Int(Double(prefix.count) * 0.6)
        if let lastSentenceEnd = prefix.lastIndex(where: { ".!?".contains($0) }),
           prefix.distance(from: prefix.startIndex, to: lastSentenceEnd) >= minBoundary {
            return String(prefix[...lastSentenceEnd])
        }
        return prefix.trimmingCharacters(in: CharacterSet(charactersIn: ",;:")) + "."
    }

    /// Estimates spoken duration in seconds for a given speech rate (baseline ~155 wpm at rate 0.52).
    public static func estimateDurationSeconds(for text: String, rate: Float = AudioBriefConfigStore.defaultRate) -> Int {
        let wordCount = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        guard wordCount > 0 else { return 0 }
        let speedMultiplier = max(0.65, Double(rate) / Double(AudioBriefConfigStore.defaultRate))
        let wordsPerSecond = (155.0 / 60.0) * speedMultiplier
        return max(3, Int((Double(wordCount) / wordsPerSecond).rounded()))
    }

    private static func replaceRegex(
        in input: String,
        pattern: String,
        with template: String,
        caseInsensitive: Bool = false
    ) -> String {
        var options: NSRegularExpression.Options = []
        if caseInsensitive {
            options.insert(.caseInsensitive)
        }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return input
        }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: template)
    }
}

// MARK: - Pure Language Detector (NaturalLanguage)

public enum AudioBriefLanguageDetector {
    /// Detects the dominant spoken language code (`"pt-BR"` for Portuguese, `"en-US"` for English)
    /// using Apple's `NaturalLanguage.NLLanguageRecognizer`.
    public static func detectLanguageCode(for text: String) -> String {
        let cleaned = AudioBriefSanitizer.cleanForSpeech(text)
        let sample = cleaned.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
        guard !sample.isEmpty else { return "en-US" }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)

        if let dominant = recognizer.dominantLanguage {
            let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
            let confidence = hypotheses[dominant] ?? 0
            if confidence >= 0.45, let mapped = mapToSpeechLocale(dominant) {
                return mapped
            }
        }

        if looksLikePortuguese(sample) {
            return "pt-BR"
        }

        if let dominant = recognizer.dominantLanguage, let mapped = mapToSpeechLocale(dominant) {
            return mapped
        }

        return "en-US"
    }

    public static func displayBadge(for languageCode: String) -> String {
        let lower = languageCode.lowercased()
        if lower.hasPrefix("pt") { return "PT-BR" }
        if lower.hasPrefix("en") { return "EN" }
        if lower.hasPrefix("es") { return "ES" }
        if lower.hasPrefix("fr") { return "FR" }
        if lower.hasPrefix("de") { return "DE" }
        if lower.hasPrefix("it") { return "IT" }
        if lower.hasPrefix("ja") { return "JA" }
        if lower.hasPrefix("ko") { return "KO" }
        if lower.hasPrefix("zh") { return "ZH" }
        return languageCode.uppercased()
    }

    private static func mapToSpeechLocale(_ language: NLLanguage) -> String? {
        switch language {
        case .portuguese: return "pt-BR"
        case .english: return "en-US"
        case .spanish: return "es-ES"
        case .french: return "fr-FR"
        case .german: return "de-DE"
        case .italian: return "it-IT"
        case .japanese: return "ja-JP"
        case .korean: return "ko-KR"
        case .simplifiedChinese: return "zh-CN"
        case .traditionalChinese: return "zh-TW"
        default: return nil
        }
    }

    private static func looksLikePortuguese(_ text: String) -> Bool {
        let lower = text.lowercased()
        let ptMarkers = ["ção", "ções", "não", "você", "também", "está", "então", "para", "como", "isso", "pelo", "pela", "sobre", "aqui"]
        var hits = 0
        for marker in ptMarkers where lower.contains(marker) {
            hits += 1
        }
        return hits >= 2
    }
}

extension AudioBriefInput {
    init(_ ingested: IngestedText) {
        self.init(text: ingested.text, sourceAppName: ingested.sourceAppName, captureMethod: ingested.method)
    }
}
