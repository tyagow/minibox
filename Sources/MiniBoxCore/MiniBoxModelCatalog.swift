import Foundation
import Observation
import SwiftUI

// MARK: - Model Option & Catalog Snapshot

public struct MiniBoxModelOption: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let displayName: String
    public let badge: String?
    public let isLive: Bool

    public init(
        id: String,
        displayName: String? = nil,
        badge: String? = nil,
        isLive: Bool = false
    ) {
        self.id = id
        self.displayName = displayName ?? id
        self.badge = badge
        self.isLive = isLive
    }

    public var menuTitle: String {
        if displayName != id && !displayName.isEmpty {
            if let badge, !badge.isEmpty {
                return "\(displayName) (\(id)) · \(badge)"
            }
            return "\(displayName) (\(id))"
        }
        if let badge, !badge.isEmpty {
            return "\(id) · \(badge)"
        }
        return id
    }
}

public enum MiniBoxModelSource: String, Equatable, Sendable {
    case curated
    case live
}

public struct MiniBoxProviderModelsState: Equatable, Sendable {
    public var models: [MiniBoxModelOption]
    public var source: MiniBoxModelSource
    public var isLoading: Bool
    public var lastUpdatedAt: Date?
    public var errorMessage: String?

    public init(
        models: [MiniBoxModelOption],
        source: MiniBoxModelSource = .curated,
        isLoading: Bool = false,
        lastUpdatedAt: Date? = nil,
        errorMessage: String? = nil
    ) {
        self.models = models
        self.source = source
        self.isLoading = isLoading
        self.lastUpdatedAt = lastUpdatedAt
        self.errorMessage = errorMessage
    }
}

// MARK: - Live Provider Model Catalog (Pure MiniBoxCore, Rule R02)

@MainActor
@Observable
public final class MiniBoxModelCatalog {
    public static let shared = MiniBoxModelCatalog()

    public nonisolated static let cacheTTL: TimeInterval = 10 * 60 // 10 minutes

    private var statesByKey: [String: MiniBoxProviderModelsState] = [:]
    private var inFlightKeys: Set<String> = []

    public init() {}

    public func cacheKey(
        backend: MiniBoxAIBackend,
        endpointURL: String,
        hasAPIKey: Bool
    ) -> String {
        let normalizedEndpoint = Self.normalizedEndpoint(for: backend, override: endpointURL)
        return "\(backend.rawValue)|\(normalizedEndpoint)|\(hasAPIKey ? "auth" : "anon")"
    }

    public func state(
        for backend: MiniBoxAIBackend,
        endpointURL: String = "",
        apiKey: String = "",
        apiKeyEnvVar: String = ""
    ) -> MiniBoxProviderModelsState {
        let resolvedKey = Self.resolveKey(for: backend, inlineKey: apiKey, customEnvVar: apiKeyEnvVar)
        let key = cacheKey(backend: backend, endpointURL: endpointURL, hasAPIKey: resolvedKey != nil)
        if let existing = statesByKey[key] {
            return existing
        }
        return MiniBoxProviderModelsState(
            models: Self.curatedModels(for: backend),
            source: .curated,
            isLoading: false
        )
    }

    /// Best default model for a backend — prefers the first live model when already discovered, else curated default.
    public func preferredDefaultModel(
        for backend: MiniBoxAIBackend,
        endpointURL: String = "",
        apiKey: String = "",
        apiKeyEnvVar: String = ""
    ) -> String {
        let current = state(for: backend, endpointURL: endpointURL, apiKey: apiKey, apiKeyEnvVar: apiKeyEnvVar)
        if current.source == .live, let first = current.models.first(where: { $0.id != "auto" }) ?? current.models.first {
            return first.id
        }
        return backend.defaultModel
    }

    /// Fetches live models from the selected provider when supported, caching for 10 minutes.
    @discardableResult
    public func refreshModels(
        for backend: MiniBoxAIBackend,
        endpointURL: String = "",
        apiKey: String = "",
        apiKeyEnvVar: String = "",
        force: Bool = false
    ) async -> MiniBoxProviderModelsState {
        let resolvedKey = Self.resolveKey(for: backend, inlineKey: apiKey, customEnvVar: apiKeyEnvVar)
        let key = cacheKey(backend: backend, endpointURL: endpointURL, hasAPIKey: resolvedKey != nil)

        if !force,
           let existing = statesByKey[key],
           existing.source == .live,
           let updated = existing.lastUpdatedAt,
           Date().timeIntervalSince(updated) < Self.cacheTTL {
            return existing
        }

        // CLI harnesses have no HTTP /models endpoint — return curated list cleanly
        guard backend.usesHTTP else {
            let curated = MiniBoxProviderModelsState(
                models: Self.curatedModels(for: backend),
                source: .curated,
                isLoading: false,
                lastUpdatedAt: Date()
            )
            statesByKey[key] = curated
            return curated
        }

        // Cloud providers that require an API key (except OpenRouter which serves /models publicly)
        if backend.requiresAPIKey && backend != .openRouter && resolvedKey == nil {
            let curated = MiniBoxProviderModelsState(
                models: Self.curatedModels(for: backend),
                source: .curated,
                isLoading: false,
                lastUpdatedAt: nil,
                errorMessage: "Add API key to load live models"
            )
            statesByKey[key] = curated
            return curated
        }

        guard !inFlightKeys.contains(key) else {
            return statesByKey[key] ?? MiniBoxProviderModelsState(models: Self.curatedModels(for: backend), isLoading: true)
        }

        inFlightKeys.insert(key)
        defer { inFlightKeys.remove(key) }

        let prior = statesByKey[key] ?? MiniBoxProviderModelsState(models: Self.curatedModels(for: backend))
        statesByKey[key] = MiniBoxProviderModelsState(
            models: prior.models,
            source: prior.source,
            isLoading: true,
            lastUpdatedAt: prior.lastUpdatedAt,
            errorMessage: nil
        )

        let normalizedEndpoint = Self.normalizedEndpoint(for: backend, override: endpointURL)
        do {
            let fetched = try await Self.fetchLiveModels(
                backend: backend,
                endpointURL: normalizedEndpoint,
                apiKey: resolvedKey
            )
            let merged = Self.mergeLiveWithCurated(live: fetched, backend: backend)
            let updatedState = MiniBoxProviderModelsState(
                models: merged,
                source: fetched.isEmpty ? .curated : .live,
                isLoading: false,
                lastUpdatedAt: Date(),
                errorMessage: fetched.isEmpty ? "No models returned; using built-in list" : nil
            )
            statesByKey[key] = updatedState
            return updatedState
        } catch {
            let fallback = MiniBoxProviderModelsState(
                models: prior.source == .live ? prior.models : Self.curatedModels(for: backend),
                source: prior.source,
                isLoading: false,
                lastUpdatedAt: prior.lastUpdatedAt,
                errorMessage: error.localizedDescription
            )
            statesByKey[key] = fallback
            return fallback
        }
    }

    public func clearCache() {
        statesByKey.removeAll()
    }

    // MARK: - Curated Defaults

    public nonisolated static func curatedModels(for backend: MiniBoxAIBackend) -> [MiniBoxModelOption] {
        switch backend {
        case .openAI:
            return [
                MiniBoxModelOption(id: "gpt-5.2", displayName: "GPT-5.2", badge: "Latest"),
                MiniBoxModelOption(id: "gpt-5.2-mini", displayName: "GPT-5.2 Mini", badge: "Fast"),
                MiniBoxModelOption(id: "gpt-5", displayName: "GPT-5"),
                MiniBoxModelOption(id: "gpt-5-mini", displayName: "GPT-5 Mini"),
                MiniBoxModelOption(id: "gpt-4.1", displayName: "GPT-4.1"),
                MiniBoxModelOption(id: "gpt-4.1-mini", displayName: "GPT-4.1 Mini"),
                MiniBoxModelOption(id: "o4-mini", displayName: "o4-mini", badge: "Reasoning"),
                MiniBoxModelOption(id: "o3", displayName: "o3", badge: "Reasoning")
            ]
        case .anthropic:
            return [
                MiniBoxModelOption(id: "claude-sonnet-4-6", displayName: "Claude Sonnet 4.6", badge: "Latest"),
                MiniBoxModelOption(id: "claude-opus-4-6", displayName: "Claude Opus 4.6", badge: "Flagship"),
                MiniBoxModelOption(id: "claude-haiku-4-5", displayName: "Claude Haiku 4.5", badge: "Fast"),
                MiniBoxModelOption(id: "claude-sonnet-4-5", displayName: "Claude Sonnet 4.5"),
                MiniBoxModelOption(id: "claude-opus-4-5", displayName: "Claude Opus 4.5")
            ]
        case .gemini:
            return [
                MiniBoxModelOption(id: "gemini-2.5-flash", displayName: "Gemini 2.5 Flash", badge: "Fast"),
                MiniBoxModelOption(id: "gemini-2.5-pro", displayName: "Gemini 2.5 Pro", badge: "Flagship"),
                MiniBoxModelOption(id: "gemini-2.5-flash-lite", displayName: "Gemini 2.5 Flash-Lite", badge: "Light"),
                MiniBoxModelOption(id: "gemini-2.0-flash", displayName: "Gemini 2.0 Flash")
            ]
        case .grok:
            return [
                MiniBoxModelOption(id: "grok-4", displayName: "Grok 4", badge: "Flagship"),
                MiniBoxModelOption(id: "grok-4-fast", displayName: "Grok 4 Fast", badge: "Fast"),
                MiniBoxModelOption(id: "grok-3", displayName: "Grok 3"),
                MiniBoxModelOption(id: "grok-3-mini", displayName: "Grok 3 Mini", badge: "Light")
            ]
        case .openRouter:
            return [
                MiniBoxModelOption(id: "anthropic/claude-sonnet-4.6", displayName: "Claude Sonnet 4.6", badge: "Anthropic"),
                MiniBoxModelOption(id: "openai/gpt-5.2-mini", displayName: "GPT-5.2 Mini", badge: "OpenAI"),
                MiniBoxModelOption(id: "google/gemini-2.5-flash", displayName: "Gemini 2.5 Flash", badge: "Google"),
                MiniBoxModelOption(id: "google/gemini-2.5-pro", displayName: "Gemini 2.5 Pro", badge: "Google"),
                MiniBoxModelOption(id: "anthropic/claude-haiku-4.5", displayName: "Claude Haiku 4.5", badge: "Fast"),
                MiniBoxModelOption(id: "deepseek/deepseek-r1", displayName: "DeepSeek R1", badge: "Reasoning")
            ]
        case .splashLocal:
            return [
                MiniBoxModelOption(id: "auto", displayName: "Auto (Active Loaded Model)", badge: "Local"),
                MiniBoxModelOption(id: "OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q4_K_M", displayName: "Qwen4-35B-A3B", badge: "Local")
            ]
        case .ollama:
            return [
                MiniBoxModelOption(id: "auto", displayName: "Auto (First Pulled Model)", badge: "Local"),
                MiniBoxModelOption(id: "qwen3:8b", displayName: "Qwen 3 8B", badge: "Local"),
                MiniBoxModelOption(id: "gemma3:12b", displayName: "Gemma 3 12B", badge: "Local"),
                MiniBoxModelOption(id: "llama3.2", displayName: "Llama 3.2", badge: "Local")
            ]
        case .lmStudio:
            return [
                MiniBoxModelOption(id: "auto", displayName: "Auto (Loaded in LM Studio)", badge: "Local")
            ]
        case .codexCLI:
            return [
                MiniBoxModelOption(id: "gpt-6-luna", displayName: "GPT-6 Luna", badge: "Fast"),
                MiniBoxModelOption(id: "gpt-6.2-sol", displayName: "GPT-6.2 Sol", badge: "Flagship"),
                MiniBoxModelOption(id: "gpt-6.2-astra", displayName: "GPT-6.2 Astra"),
                MiniBoxModelOption(id: "gpt-6.1-terra", displayName: "GPT-6.1 Terra"),
                MiniBoxModelOption(id: "gpt-5.2", displayName: "GPT-5.2"),
                MiniBoxModelOption(id: "o4-mini", displayName: "o4-mini")
            ]
        case .claudeCLI:
            return [
                MiniBoxModelOption(id: "claude-haiku-5-5", displayName: "Claude Haiku 5.5", badge: "Fast"),
                MiniBoxModelOption(id: "claude-sonnet-5-5", displayName: "Claude Sonnet 5.5", badge: "Balanced"),
                MiniBoxModelOption(id: "claude-opus-5-5", displayName: "Claude Opus 5.5", badge: "Flagship"),
                MiniBoxModelOption(id: "claude-sonnet-4-6", displayName: "Claude Sonnet 4.6"),
                MiniBoxModelOption(id: "claude-opus-4-6", displayName: "Claude Opus 4.6")
            ]
        case .antigravityCLI:
            return [
                MiniBoxModelOption(id: "gemini-4-neon-medium", displayName: "Gemini 4 Neon (Medium)", badge: "CLI"),
                MiniBoxModelOption(id: "gemini-4-neon-high", displayName: "Gemini 4 Neon (High)", badge: "CLI"),
                MiniBoxModelOption(id: "gemini-4-carbon-medium", displayName: "Gemini 4 Carbon (Medium)", badge: "Fast"),
                MiniBoxModelOption(id: "gemini-4-hydrogen-medium", displayName: "Gemini 4 Hydrogen (Medium)", badge: "CLI"),
                MiniBoxModelOption(id: "claude-opus-5-5-medium", displayName: "Claude Opus 5.5 (Medium)", badge: "CLI"),
                MiniBoxModelOption(id: "claude-sonnet-5-5-medium", displayName: "Claude Sonnet 5.5 (Medium)", badge: "CLI")
            ]
        case .geminiCLI:
            return [MiniBoxModelOption(id: "auto", displayName: "Automático")] + curatedModels(for: .gemini)
        case .cursorCLI:
            return [MiniBoxModelOption(id: "auto", displayName: "Automático")]
        case .piCLI:
            return [
                MiniBoxModelOption(id: "default", displayName: "Pi Default", badge: "CLI"),
                MiniBoxModelOption(id: "splash/OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q4_K_M", displayName: "Splash Qwen4-35B-A3B", badge: "Local")
            ]
        case .openAICompatible:
            return [
                MiniBoxModelOption(id: "auto", displayName: "Automático (padrão do servidor)"),
                MiniBoxModelOption(id: "gpt-5.2-mini", displayName: "GPT-5.2 Mini"),
                MiniBoxModelOption(id: "gpt-4.1-mini", displayName: "GPT-4.1 Mini")
            ]
        case .customCLI:
            return [
                MiniBoxModelOption(id: "default", displayName: "CLI Default")
            ]
        }
    }

    // MARK: - Network Fetchers

    private nonisolated static func normalizedEndpoint(for backend: MiniBoxAIBackend, override: String) -> String {
        let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.isEmpty ? backend.defaultEndpointURL : trimmed
        return raw.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func resolveKey(
        for backend: MiniBoxAIBackend,
        inlineKey: String,
        customEnvVar: String
    ) -> String? {
        MiniBoxAIKeyVault.resolveKey(
            for: backend.vaultProvider,
            inlineKey: inlineKey,
            customEnvVar: customEnvVar.isEmpty ? backend.defaultAPIKeyEnvVar : customEnvVar
        )
    }

    private nonisolated static func fetchLiveModels(
        backend: MiniBoxAIBackend,
        endpointURL: String,
        apiKey: String?
    ) async throws -> [MiniBoxModelOption] {
        switch backend {
        case .openAI:
            guard let url = URL(string: "\(endpointURL)/models") else { return [] }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            if let apiKey { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
            let (data, resp) = try await URLSession.shared.data(for: req)
            try validateHTTP(resp, provider: "OpenAI")
            return parseOpenAIModels(data: data)

        case .anthropic:
            guard let url = URL(string: "\(endpointURL)/models?limit=40") else { return [] }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            if let apiKey { req.setValue(apiKey, forHTTPHeaderField: "x-api-key") }
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let (data, resp) = try await URLSession.shared.data(for: req)
            try validateHTTP(resp, provider: "Anthropic")
            return parseAnthropicModels(data: data)

        case .gemini:
            var components = URLComponents(string: "\(endpointURL)/models")
            var items = [URLQueryItem(name: "pageSize", value: "80")]
            if let apiKey { items.append(URLQueryItem(name: "key", value: apiKey)) }
            components?.queryItems = items
            guard let url = components?.url else { return [] }
            let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            let (data, resp) = try await URLSession.shared.data(for: req)
            try validateHTTP(resp, provider: "Gemini")
            return parseGeminiModels(data: data)

        case .grok:
            guard let url = URL(string: "\(endpointURL)/models") else { return [] }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            if let apiKey { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
            let (data, resp) = try await URLSession.shared.data(for: req)
            try validateHTTP(resp, provider: "Grok")
            return parseOpenAICompatibleModels(data: data, badge: "xAI")

        case .openRouter:
            guard let url = URL(string: "\(endpointURL)/models") else { return [] }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            if let apiKey { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
            let (data, resp) = try await URLSession.shared.data(for: req)
            try validateHTTP(resp, provider: "OpenRouter")
            return parseOpenRouterModels(data: data)

        case .ollama:
            // Prefer native Ollama /api/tags (strip trailing /v1 if present), fallback to /v1/models
            let rootBase = endpointURL.hasSuffix("/v1")
                ? String(endpointURL.dropLast(3))
                : endpointURL
            if let tagsURL = URL(string: "\(rootBase)/api/tags") {
                let req = URLRequest(url: tagsURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
                if let (data, resp) = try? await URLSession.shared.data(for: req),
                   let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                    let parsed = parseOllamaTags(data: data)
                    if !parsed.isEmpty { return parsed }
                }
            }
            guard let modelsURL = URL(string: "\(endpointURL)/models") else { return [] }
            let req = URLRequest(url: modelsURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
            let (data, resp) = try await URLSession.shared.data(for: req)
            try validateHTTP(resp, provider: "Ollama")
            return parseOpenAICompatibleModels(data: data, badge: "Local")

        case .splashLocal, .lmStudio, .openAICompatible:
            guard let url = URL(string: "\(endpointURL)/models") else { return [] }
            let timeout: TimeInterval = backend.isLocal ? 3 : 8
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
            if let apiKey, !apiKey.isEmpty {
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            let (data, resp) = try await URLSession.shared.data(for: req)
            try validateHTTP(resp, provider: backend.shortName)
            return parseOpenAICompatibleModels(data: data, badge: backend.isLocal ? "Local" : "Live")

        case .codexCLI, .claudeCLI, .antigravityCLI, .piCLI, .geminiCLI, .cursorCLI, .customCLI:
            return []
        }
    }

    private nonisolated static func validateHTTP(_ response: URLResponse, provider: String) throws {
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "MiniBoxModelCatalog", code: -1, userInfo: [NSLocalizedDescriptionKey: "\(provider): invalid HTTP response"])
        }
        guard (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "MiniBoxModelCatalog", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "\(provider) returned HTTP \(http.statusCode)"])
        }
    }

    private nonisolated static func mergeLiveWithCurated(
        live: [MiniBoxModelOption],
        backend: MiniBoxAIBackend
    ) -> [MiniBoxModelOption] {
        guard !live.isEmpty else { return curatedModels(for: backend) }
        if backend.isLocal || backend == .openAICompatible {
            var result: [MiniBoxModelOption] = [
                MiniBoxModelOption(id: "auto", displayName: "Auto (Active Model)", badge: backend.isLocal ? "Local" : nil, isLive: true)
            ]
            var seen: Set<String> = ["auto"]
            for item in live where seen.insert(item.id).inserted {
                result.append(item)
            }
            return result
        }
        return live
    }

    // MARK: - Pure Response Parsers (Testable)

    public nonisolated static func parseOpenAIModels(data: Data) -> [MiniBoxModelOption] {
        struct Wire: Decodable {
            struct Item: Decodable {
                let id: String
                let created: Int?
            }
            let data: [Item]
        }

        guard let decoded = try? JSONDecoder().decode(Wire.self, from: data) else { return [] }

        let excludedSubstrings = [
            "embedding", "tts", "whisper", "dall-e", "moderation", "audio",
            "realtime", "transcribe", "image", "search", "sora", "instruct",
            "babbage", "davinci", "curie", "ada", "codex-mini-latest"
        ]
        let allowedPrefixes = ["gpt-", "o1", "o3", "o4", "chatgpt-"]

        let filtered = decoded.data.filter { item in
            let lower = item.id.lowercased()
            guard allowedPrefixes.contains(where: { lower.hasPrefix($0) }) else { return false }
            guard !excludedSubstrings.contains(where: { lower.contains($0) }) else { return false }
            return true
        }

        let sorted = filtered.sorted { lhs, rhs in
            let lCreated = lhs.created ?? 0
            let rCreated = rhs.created ?? 0
            if lCreated != rCreated { return lCreated > rCreated }
            return lhs.id.localizedStandardCompare(rhs.id) == .orderedDescending
        }

        var seen: Set<String> = []
        var options: [MiniBoxModelOption] = []
        for item in sorted where seen.insert(item.id).inserted {
            let lower = item.id.lowercased()
            let badge: String? = (lower.hasPrefix("o1") || lower.hasPrefix("o3") || lower.hasPrefix("o4")) ? "Reasoning" : nil
            options.append(MiniBoxModelOption(id: item.id, displayName: item.id, badge: badge, isLive: true))
            if options.count >= 30 { break }
        }
        return options
    }

    public nonisolated static func parseAnthropicModels(data: Data) -> [MiniBoxModelOption] {
        struct Wire: Decodable {
            struct Item: Decodable {
                let id: String
                let display_name: String?
                let created_at: String?
            }
            let data: [Item]
        }

        guard let decoded = try? JSONDecoder().decode(Wire.self, from: data) else { return [] }

        let sorted = decoded.data.sorted { lhs, rhs in
            let lDate = lhs.created_at ?? ""
            let rDate = rhs.created_at ?? ""
            if lDate != rDate { return lDate > rDate }
            return lhs.id.localizedStandardCompare(rhs.id) == .orderedDescending
        }

        var seen: Set<String> = []
        return sorted.compactMap { item in
            guard seen.insert(item.id).inserted else { return nil }
            let label = (item.display_name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                $0.isEmpty ? nil : $0
            } ?? item.id
            return MiniBoxModelOption(id: item.id, displayName: label, badge: nil, isLive: true)
        }
    }

    public nonisolated static func parseGeminiModels(data: Data) -> [MiniBoxModelOption] {
        struct Wire: Decodable {
            struct Item: Decodable {
                let name: String
                let displayName: String?
                let supportedGenerationMethods: [String]?
            }
            let models: [Item]?
        }

        guard let decoded = try? JSONDecoder().decode(Wire.self, from: data),
              let models = decoded.models else { return [] }

        let excluded = ["embedding", "aqa", "imagen", "veo", "tts", "robotics", "vision", "tuning", "1.0"]

        let filtered = models.compactMap { item -> MiniBoxModelOption? in
            let methods = item.supportedGenerationMethods ?? []
            guard methods.contains("generateContent") else { return nil }
            let cleanID = item.name.hasPrefix("models/")
                ? String(item.name.dropFirst("models/".count))
                : item.name
            let lower = cleanID.lowercased()
            guard lower.hasPrefix("gemini-") else { return nil }
            guard !excluded.contains(where: { lower.contains($0) }) else { return nil }
            let label = (item.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                $0.isEmpty ? nil : $0
            } ?? cleanID
            return MiniBoxModelOption(id: cleanID, displayName: label, badge: nil, isLive: true)
        }

        let sorted = filtered.sorted { lhs, rhs in
            let lScore = geminiRankScore(lhs.id)
            let rScore = geminiRankScore(rhs.id)
            if lScore != rScore { return lScore > rScore }
            return lhs.id.localizedStandardCompare(rhs.id) == .orderedDescending
        }

        var seen: Set<String> = []
        return Array(sorted.filter { seen.insert($0.id).inserted }.prefix(25))
    }

    private nonisolated static func geminiRankScore(_ id: String) -> Int {
        let lower = id.lowercased()
        var score = 0
        if lower.contains("gemini-3") { score += 400 }
        else if lower.contains("gemini-2.5") { score += 300 }
        else if lower.contains("gemini-2.0") { score += 200 }
        else if lower.contains("gemini-1.5") { score += 100 }

        if lower.contains("flash") && !lower.contains("lite") { score += 30 }
        else if lower.contains("pro") { score += 25 }
        else if lower.contains("flash-lite") { score += 20 }

        if lower.contains("exp") || lower.contains("preview") { score -= 10 }
        if lower.contains("-001") || lower.contains("-002") { score -= 15 }
        return score
    }

    public nonisolated static func parseOpenRouterModels(data: Data) -> [MiniBoxModelOption] {
        struct Wire: Decodable {
            struct Item: Decodable {
                let id: String
                let name: String?
                let created: Int?
            }
            let data: [Item]
        }

        guard let decoded = try? JSONDecoder().decode(Wire.self, from: data) else { return [] }

        let topVendors = ["anthropic/", "openai/", "google/", "deepseek/", "x-ai/", "meta-llama/", "qwen/", "mistralai/"]
        let excluded = ["embedding", "moderation", "image", "whisper", "tts", ":free-legacy"]

        let candidates = decoded.data.filter { item in
            let lower = item.id.lowercased()
            guard topVendors.contains(where: { lower.hasPrefix($0) }) else { return false }
            guard !excluded.contains(where: { lower.contains($0) }) else { return false }
            return true
        }

        let sorted = candidates.sorted { lhs, rhs in
            let lCreated = lhs.created ?? 0
            let rCreated = rhs.created ?? 0
            if lCreated != rCreated { return lCreated > rCreated }
            return lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
        }

        var seen: Set<String> = []
        var options: [MiniBoxModelOption] = []
        for item in sorted where seen.insert(item.id).inserted {
            let vendor = item.id.split(separator: "/").first.map { String($0).capitalized }
            let cleanName = (item.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                $0.isEmpty ? nil : $0
            } ?? item.id
            options.append(MiniBoxModelOption(id: item.id, displayName: cleanName, badge: vendor, isLive: true))
            if options.count >= 35 { break }
        }
        return options
    }

    public nonisolated static func parseOllamaTags(data: Data) -> [MiniBoxModelOption] {
        struct Wire: Decodable {
            struct Item: Decodable {
                let name: String
            }
            let models: [Item]?
        }

        guard let decoded = try? JSONDecoder().decode(Wire.self, from: data),
              let models = decoded.models else { return [] }

        var seen: Set<String> = []
        return models.compactMap { item in
            let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return nil }
            return MiniBoxModelOption(id: trimmed, displayName: trimmed, badge: "Local", isLive: true)
        }
    }

    public nonisolated static func parseOpenAICompatibleModels(data: Data, badge: String?) -> [MiniBoxModelOption] {
        struct Wire: Decodable {
            struct Item: Decodable {
                let id: String
            }
            let data: [Item]?
        }

        guard let decoded = try? JSONDecoder().decode(Wire.self, from: data),
              let items = decoded.data else { return [] }

        var seen: Set<String> = []
        return items.compactMap { item in
            let trimmed = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return nil }
            return MiniBoxModelOption(id: trimmed, displayName: trimmed, badge: badge, isLive: true)
        }
    }
}

// MARK: - Reusable Live Model Dropdown Picker (SwiftUI)

@MainActor
public struct MiniBoxModelPicker: View {
    private static let customTag = "__minibox_custom_model__"

    public let backend: MiniBoxAIBackend
    @Binding public var model: String
    public var endpointURL: String
    public var apiKey: String
    public var apiKeyEnvVar: String
    public var compact: Bool

    @Bindable private var catalog = MiniBoxModelCatalog.shared
    @Bindable private var keyVault = MiniBoxAIKeyVault.shared
    @State private var isEditingCustom = false
    @State private var customDraft = ""

    public init(
        backend: MiniBoxAIBackend,
        model: Binding<String>,
        endpointURL: String = "",
        apiKey: String = "",
        apiKeyEnvVar: String = "",
        compact: Bool = false
    ) {
        self.backend = backend
        self._model = model
        self.endpointURL = endpointURL
        self.apiKey = apiKey
        self.apiKeyEnvVar = apiKeyEnvVar
        self.compact = compact
    }

    private var catalogState: MiniBoxProviderModelsState {
        catalog.state(
            for: backend,
            endpointURL: endpointURL,
            apiKey: apiKey,
            apiKeyEnvVar: apiKeyEnvVar
        )
    }

    private var options: [MiniBoxModelOption] {
        var list = catalogState.models
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && !list.contains(where: { $0.id == trimmed }) {
            list.insert(
                MiniBoxModelOption(id: trimmed, displayName: trimmed, badge: "Custom"),
                at: 0
            )
        }
        return list
    }

    private var taskIdentity: String {
        let vaultConfigured = backend.vaultProvider.map { keyVault.keySource(for: $0).isConfigured } ?? false
        return "\(backend.rawValue)|\(endpointURL)|\(apiKey.isEmpty ? "0" : "1")|\(apiKeyEnvVar)|\(vaultConfigured ? "v1" : "v0")"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isEditingCustom {
                HStack(spacing: 6) {
                    TextField(backend.defaultModel, text: $customDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: compact ? 11.5 : 12, design: .monospaced))
                        .onSubmit { commitCustomModel() }

                    Button("Apply") {
                        commitCustomModel()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        isEditingCustom = false
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Back to model dropdown")
                }
            } else {
                HStack(spacing: 6) {
                    Picker("Model", selection: pickerBinding) {
                        ForEach(options) { option in
                            Text(option.menuTitle).tag(option.id)
                        }
                        Divider()
                        Text("Custom model ID…").tag(Self.customTag)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if backend.usesHTTP {
                        Button {
                            Task {
                                await refreshAndAutoFill(force: true)
                            }
                        } label: {
                            if catalogState.isLoading {
                                ProgressView()
                                    .controlSize(.mini)
                                    .frame(width: 14, height: 14)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(catalogState.source == .live ? MiniBoxTheme.signalGreen : .secondary)
                                    .frame(width: 14, height: 14)
                            }
                        }
                        .buttonStyle(.borderless)
                        .disabled(catalogState.isLoading)
                        .help(refreshTooltip)
                    }
                }
            }

            if !compact {
                statusStrip
            }
        }
        .task(id: taskIdentity) {
            await refreshAndAutoFill(force: false)
        }
    }

    private var pickerBinding: Binding<String> {
        Binding(
            get: {
                let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
                return options.first?.id ?? backend.defaultModel
            },
            set: { newValue in
                if newValue == Self.customTag {
                    customDraft = model
                    isEditingCustom = true
                } else {
                    model = newValue
                }
            }
        )
    }

    private var refreshTooltip: String {
        if catalogState.isLoading {
            return "Fetching latest models from \(backend.shortName)…"
        }
        if catalogState.source == .live {
            return "Live models loaded from \(backend.shortName) (\(catalogState.models.count)) — click to refresh"
        }
        return "Fetch latest available models from \(backend.shortName)"
    }

    @ViewBuilder
    private var statusStrip: some View {
        HStack(spacing: 5) {
            if catalogState.isLoading {
                Text("Fetching latest \(backend.shortName) models…")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else if catalogState.source == .live {
                Circle()
                    .fill(MiniBoxTheme.signalGreen)
                    .frame(width: 5, height: 5)
                Text("Live from \(backend.shortName) · \(catalogState.models.count) models")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            } else if let err = catalogState.errorMessage, !err.isEmpty {
                Text("Built-in list · \(err)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary.opacity(0.85))
                    .lineLimit(1)
            } else {
                Text("Curated \(backend.shortName) models")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary.opacity(0.85))
            }
        }
    }

    private func commitCustomModel() {
        let trimmed = customDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            model = trimmed
        }
        isEditingCustom = false
    }

    private func refreshAndAutoFill(force: Bool) async {
        let result = await catalog.refreshModels(
            for: backend,
            endpointURL: endpointURL,
            apiKey: apiKey,
            apiKeyEnvVar: apiKeyEnvVar,
            force: force
        )
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        // Auto-fill when empty, or when using a built-in default on a live cloud API that returned fresh models
        if trimmed.isEmpty, let first = result.models.first {
            model = first.id
        } else if result.source == .live,
                  !backend.isLocal,
                  trimmed == backend.defaultModel,
                  !result.models.contains(where: { $0.id == trimmed }),
                  let first = result.models.first {
            model = first.id
        }
    }
}
