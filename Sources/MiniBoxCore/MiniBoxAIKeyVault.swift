import Foundation
import Observation

/// Canonical AI cloud provider identifiers shared across all MiniBox mini-apps.
/// Pure `MiniBoxCore` primitive (Rule R02 — zero `*Tool` dependencies) so any current or future
/// community mini-app can resolve user-configured API keys or environment variables cleanly.
public enum MiniBoxAIKeyProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case openAI = "openai"
    case anthropic = "anthropic"
    case gemini = "gemini"
    case grok = "grok"
    case openRouter = "openrouter"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .gemini: return "Google Gemini"
        case .grok: return "xAI Grok"
        case .openRouter: return "OpenRouter"
        }
    }

    public var defaultEnvVar: String {
        switch self {
        case .openAI: return "OPENAI_API_KEY"
        case .anthropic: return "ANTHROPIC_API_KEY"
        case .gemini: return "GEMINI_API_KEY"
        case .grok: return "XAI_API_KEY"
        case .openRouter: return "OPENROUTER_API_KEY"
        }
    }

    public var alternateEnvVars: [String] {
        switch self {
        case .gemini: return ["GOOGLE_API_KEY"]
        case .grok: return ["GROK_API_KEY"]
        default: return []
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .grok: return "https://api.x.ai/v1"
        case .openRouter: return "https://openrouter.ai/api/v1"
        }
    }

    public var placeholderKey: String {
        switch self {
        case .openAI: return "sk-..."
        case .anthropic: return "sk-ant-..."
        case .gemini: return "AIza..."
        case .grok: return "xai-..."
        case .openRouter: return "sk-or-..."
        }
    }

    public var storageKey: String {
        "minibox.ai.key.\(rawValue)"
    }
}

public enum MiniBoxAIKeySource: Equatable, Sendable {
    case saved
    case environment(String)
    case none

    public var badgeText: String {
        switch self {
        case .saved: return "Saved Key"
        case .environment(let env): return "ENV · \(env)"
        case .none: return "Not Set"
        }
    }

    public var isConfigured: Bool {
        if case .none = self { return false }
        return true
    }
}

/// Shared, thread-safe API key store for all MiniBox mini-apps.
/// Resolution order: explicit inline override -> saved MiniBox key -> environment variable.
@MainActor
@Observable
public final class MiniBoxAIKeyVault {
    public static let shared = MiniBoxAIKeyVault()

    private let defaults: UserDefaults

    /// Observable dictionary mirroring persisted keys so SwiftUI settings update live.
    public private(set) var savedKeys: [MiniBoxAIKeyProvider: String] = [:]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for provider in MiniBoxAIKeyProvider.allCases {
            let value = defaults.string(forKey: provider.storageKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            savedKeys[provider] = value
        }
    }

    public func savedKey(for provider: MiniBoxAIKeyProvider) -> String {
        savedKeys[provider] ?? ""
    }

    public func setSavedKey(_ rawKey: String, for provider: MiniBoxAIKeyProvider) {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        savedKeys[provider] = trimmed
        if trimmed.isEmpty {
            defaults.removeObject(forKey: provider.storageKey)
        } else {
            defaults.set(trimmed, forKey: provider.storageKey)
        }
    }

    public func clearAllKeys() {
        for provider in MiniBoxAIKeyProvider.allCases {
            setSavedKey("", for: provider)
        }
    }

    public func keySource(
        for provider: MiniBoxAIKeyProvider,
        customEnvVar: String = "",
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> MiniBoxAIKeySource {
        if !savedKey(for: provider).isEmpty {
            return .saved
        }
        let envCandidates = Self.candidateEnvVars(for: provider, customEnvVar: customEnvVar)
        for envName in envCandidates {
            if let val = environment[envName]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !val.isEmpty {
                return .environment(envName)
            }
        }
        return .none
    }

    /// Thread-safe, `nonisolated` key lookup safe to call from actors and background tasks.
    public nonisolated static func resolveKey(
        for provider: MiniBoxAIKeyProvider?,
        inlineKey: String = "",
        customEnvVar: String = "",
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        let inline = inlineKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !inline.isEmpty {
            return inline
        }

        let trimmedEnv = customEnvVar.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedEnv.isEmpty,
           let val = environment[trimmedEnv]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !val.isEmpty {
            return val
        }

        guard let provider else { return nil }

        if let stored = defaults.string(forKey: provider.storageKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !stored.isEmpty {
            return stored
        }

        for envName in candidateEnvVars(for: provider, customEnvVar: "") {
            if let val = environment[envName]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !val.isEmpty {
                return val
            }
        }

        return nil
    }

    private nonisolated static func candidateEnvVars(
        for provider: MiniBoxAIKeyProvider,
        customEnvVar: String
    ) -> [String] {
        var list: [String] = []
        let trimmed = customEnvVar.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { list.append(trimmed) }
        list.append(provider.defaultEnvVar)
        list.append(contentsOf: provider.alternateEnvVars)
        return list
    }
}
