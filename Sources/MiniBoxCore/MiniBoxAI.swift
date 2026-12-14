import CoreGraphics
import Darwin
import Foundation
import ImageIO
import Network
import Observation
import UniformTypeIdentifiers

// MARK: - Shared AI Provider Backend & Effort (Pure MiniBoxCore, Rule R02)

/// Universal AI provider backends available to ALL MiniBox mini-apps (Cloud APIs, Local servers, CLI harnesses).
public enum MiniBoxAIBackend: String, CaseIterable, Identifiable, Codable, Sendable {
    // Cloud APIs
    case openAI = "openai"
    case anthropic = "anthropic"
    case gemini = "gemini"
    case grok = "grok"
    case openRouter = "openrouter"
    // Local Servers
    case splashLocal = "splash"
    case ollama = "ollama"
    case lmStudio = "lmstudio"
    // CLI Harnesses (MCP-capable)
    case codexCLI = "codex"
    case claudeCLI = "claude"
    case antigravityCLI = "antigravity"
    case piCLI = "pi"
    // Custom
    case openAICompatible = "openai_http"
    case customCLI = "custom_cli"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openAI: return "OpenAI API"
        case .anthropic: return "Anthropic API (Claude)"
        case .gemini: return "Google Gemini API"
        case .grok: return "xAI Grok API"
        case .openRouter: return "OpenRouter API"
        case .splashLocal: return "Splash Local"
        case .ollama: return "Ollama Local (127.0.0.1:11434)"
        case .lmStudio: return "LM Studio Local (127.0.0.1:1234)"
        case .codexCLI: return "Codex CLI (MCP)"
        case .claudeCLI: return "Claude Code CLI (MCP)"
        case .antigravityCLI: return "Antigravity CLI (agy)"
        case .piCLI: return "Pi CLI"
        case .openAICompatible: return "Custom OpenAI-Compatible HTTP"
        case .customCLI: return "Custom CLI Harness"
        }
    }

    public var shortName: String {
        switch self {
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .gemini: return "Gemini"
        case .grok: return "Grok"
        case .openRouter: return "OpenRouter"
        case .splashLocal: return "Splash"
        case .ollama: return "Ollama"
        case .lmStudio: return "LM Studio"
        case .codexCLI: return "Codex"
        case .claudeCLI: return "Claude"
        case .antigravityCLI: return "Antigravity"
        case .piCLI: return "Pi"
        case .openAICompatible: return "HTTP"
        case .customCLI: return "CLI"
        }
    }

    public var defaultModel: String {
        switch self {
        case .openAI: return "gpt-5.2-mini"
        case .anthropic: return "claude-sonnet-4-6"
        case .gemini: return "gemini-2.5-flash"
        case .grok: return "grok-4"
        case .openRouter: return "anthropic/claude-sonnet-4.6"
        case .splashLocal: return "auto"
        case .ollama: return "qwen3:8b"
        case .lmStudio: return "auto"
        case .codexCLI: return "gpt-6-luna"
        case .claudeCLI: return "claude-haiku-5-5"
        case .antigravityCLI: return "gemini-4-neon-medium"
        case .piCLI: return "default"
        case .openAICompatible: return "auto"
        case .customCLI: return "default"
        }
    }

    public var defaultEndpointURL: String {
        switch self {
        case .openAI: return MiniBoxAIKeyProvider.openAI.defaultBaseURL
        case .anthropic: return MiniBoxAIKeyProvider.anthropic.defaultBaseURL
        case .gemini: return MiniBoxAIKeyProvider.gemini.defaultBaseURL
        case .grok: return MiniBoxAIKeyProvider.grok.defaultBaseURL
        case .openRouter: return MiniBoxAIKeyProvider.openRouter.defaultBaseURL
        case .splashLocal: return MiniBoxSplashTier.fast.endpointURL
        case .ollama: return "http://127.0.0.1:11434/v1"
        case .lmStudio: return "http://127.0.0.1:1234/v1"
        case .openAICompatible: return "https://api.openai.com/v1"
        case .codexCLI, .claudeCLI, .antigravityCLI, .piCLI, .customCLI: return ""
        }
    }

    public var defaultAPIKeyEnvVar: String {
        vaultProvider?.defaultEnvVar ?? ""
    }

    public var vaultProvider: MiniBoxAIKeyProvider? {
        switch self {
        case .openAI: return .openAI
        case .anthropic: return .anthropic
        case .gemini: return .gemini
        case .grok: return .grok
        case .openRouter: return .openRouter
        default: return nil
        }
    }

    public var usesHTTP: Bool {
        switch self {
        case .openAI, .anthropic, .gemini, .grok, .openRouter, .splashLocal, .ollama, .lmStudio, .openAICompatible:
            return true
        case .codexCLI, .claudeCLI, .antigravityCLI, .piCLI, .customCLI:
            return false
        }
    }

    public var isLocal: Bool {
        switch self {
        case .splashLocal, .ollama, .lmStudio:
            return true
        default:
            return false
        }
    }

    public var requiresAPIKey: Bool {
        switch self {
        case .openAI, .anthropic, .gemini, .grok, .openRouter:
            return true
        default:
            return false
        }
    }

    public var suggestedModels: [String] {
        MiniBoxModelCatalog.curatedModels(for: self).map(\.id)
    }

    /// Discovers live loopback Splash runtime endpoints from `~/Library/Application Support/Splash/runtime/serve-*.lock`,
    /// ignoring stale dead-PID lock files, symlinks, and non-loopback hosts, ordered newest-first.
    public static func discoveredSplashEndpoints(runtimeDirectory: URL? = nil) -> [String] {
        let dir = runtimeDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Splash/runtime", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let lockFiles = entries.filter { url in
            let name = url.lastPathComponent
            return name.hasPrefix("serve-") && name.hasSuffix(".lock")
        }.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }

        var endpoints: [String] = []
        for file in lockFiles {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  let size = values.fileSize, size > 0, size <= 4096,
                  let data = try? Data(contentsOf: file),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rawPID = json["pid"] as? Int, rawPID > 0,
                  let pid = pid_t(exactly: rawPID),
                  let port = json["port"] as? Int, (1...65535).contains(port) else {
                continue
            }
            guard kill(pid, 0) == 0 || errno == EPERM else { continue }
            let rawHost = ((json["host"] as? String) ?? "127.0.0.1")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let hostPart: String
            switch rawHost {
            case "127.0.0.1", "localhost": hostPart = "127.0.0.1"
            case "::1", "[::1]": hostPart = "[::1]"
            default: continue
            }
            let endpoint = "http://\(hostPart):\(port)/v1"
            if !endpoints.contains(endpoint) {
                endpoints.append(endpoint)
            }
        }
        return endpoints
    }
}

public enum MiniBoxAIEffort: String, CaseIterable, Identifiable, Codable, Sendable {
    case off
    case low
    case medium
    case high
    case xhigh

    public var id: String { rawValue }

    /// User-facing PT-BR label. Persistence and provider APIs use `rawValue`, never this.
    public var label: String {
        switch self {
        case .off: return "Desligado"
        case .low: return "Baixo"
        case .medium: return "Médio"
        case .high: return "Alto"
        case .xhigh: return "Máximo"
        }
    }
}

public struct MiniBoxAIProfile: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String { "\(backend.rawValue):\(model):\(effort.rawValue)" }
    public var backend: MiniBoxAIBackend
    public var model: String
    public var effort: MiniBoxAIEffort
    public var endpointURL: String
    public var apiKeyEnvVar: String
    public var apiKey: String
    public var customCommand: String
    public var timeoutSeconds: Int

    public init(
        backend: MiniBoxAIBackend,
        model: String? = nil,
        effort: MiniBoxAIEffort = .low,
        endpointURL: String? = nil,
        apiKeyEnvVar: String? = nil,
        apiKey: String = "",
        customCommand: String = "",
        timeoutSeconds: Int = 90
    ) {
        self.backend = backend
        self.model = model ?? backend.defaultModel
        self.effort = effort
        self.endpointURL = endpointURL ?? backend.defaultEndpointURL
        self.apiKeyEnvVar = apiKeyEnvVar ?? backend.defaultAPIKeyEnvVar
        self.apiKey = apiKey
        self.customCommand = customCommand
        self.timeoutSeconds = timeoutSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case backend, model, effort, endpointURL, apiKeyEnvVar, apiKey, customCommand, timeoutSeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let backend = try c.decode(MiniBoxAIBackend.self, forKey: .backend)
        self.backend = backend
        self.model = try c.decodeIfPresent(String.self, forKey: .model) ?? backend.defaultModel
        self.effort = try c.decodeIfPresent(MiniBoxAIEffort.self, forKey: .effort) ?? .low
        self.endpointURL = try c.decodeIfPresent(String.self, forKey: .endpointURL) ?? backend.defaultEndpointURL
        self.apiKeyEnvVar = try c.decodeIfPresent(String.self, forKey: .apiKeyEnvVar) ?? backend.defaultAPIKeyEnvVar
        self.apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        self.customCommand = try c.decodeIfPresent(String.self, forKey: .customCommand) ?? ""
        self.timeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? 90
    }

    public var resolvedEndpointURL: String {
        let trimmed = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.isEmpty ? backend.defaultEndpointURL : trimmed
        return raw.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    public func resolvedAPIKey(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        MiniBoxAIKeyVault.resolveKey(
            for: backend.vaultProvider,
            inlineKey: apiKey,
            customEnvVar: apiKeyEnvVar,
            defaults: defaults,
            environment: environment
        )
    }

    public var badgeLabel: String {
        if let tier = MiniBoxSplashTier.from(profile: self) {
            return "\(tier.shortBadge) · \(effort.label)"
        }
        let modelShort = model == "auto" ? (backend.isLocal ? "Local" : "Auto") : Self.shortName(model)
        // A model on the user's own server needs no transport name.
        return MiniBoxPrivateEndpoint.isPrivate(self) ? "\(modelShort) · \(effort.label)"
            : "\(backend.shortName) · \(modelShort) · \(effort.label)"
    }

    /// "org/Qwen3.8-Flash-Next-GSQ-RCO-abliterated-GGUF:IQ3_S" reads "Qwen3.8 Flash Next". Packaging details help nobody.
    public static func shortName(_ model: String) -> String {
        let file = model.split(separator: "/").last.map(String.init) ?? model
        guard file.localizedCaseInsensitiveContains("gguf") else { return file }
        let packaging: Set<String> = ["gguf", "gsq", "rco", "mtp", "abliterated", "uncensored", "instruct", "aggressive"]
        let words = file.prefix { $0 != ":" }.split(separator: "-").prefix { !packaging.contains($0.lowercased()) }
        return words.isEmpty ? file : words.joined(separator: " ")
    }
}

// MARK: - Global Fallback Configuration (Local -> Cloud Zero-Friction Resilience)

@MainActor
@Observable
public final class MiniBoxAIFallbackStore {
    public static let shared = MiniBoxAIFallbackStore()

    public nonisolated static let enabledKey = "minibox.ai.fallback.enabled"
    public nonisolated static let profileKey = "minibox.ai.fallback.profile"

    public var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.enabledKey) }
    }

    public var fallbackProfile: MiniBoxAIProfile {
        didSet { saveProfile() }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.enabledKey) != nil {
            self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        } else {
            self.isEnabled = true
        }

        if let data = defaults.data(forKey: Self.profileKey),
           let decoded = try? JSONDecoder().decode(MiniBoxAIProfile.self, from: data) {
            self.fallbackProfile = decoded
        } else {
            self.fallbackProfile = MiniBoxAIProfile(backend: .gemini, model: "gemini-2.5-flash", effort: .low)
        }
    }

    private func saveProfile() {
        if let data = try? JSONEncoder().encode(fallbackProfile) {
            defaults.set(data, forKey: Self.profileKey)
        }
    }

    /// Thread-safe static lookup so actors can read the active fallback without MainActor hops.
    public nonisolated static func activeFallbackProfile(
        defaults: UserDefaults = .standard
    ) -> MiniBoxAIProfile? {
        let enabled: Bool
        if defaults.object(forKey: enabledKey) != nil {
            enabled = defaults.bool(forKey: enabledKey)
        } else {
            enabled = true
        }
        guard enabled else { return nil }
        if let data = defaults.data(forKey: profileKey),
           let decoded = try? JSONDecoder().decode(MiniBoxAIProfile.self, from: data) {
            return decoded
        }
        return MiniBoxAIProfile(backend: .gemini, model: "gemini-2.5-flash", effort: .low)
    }

    /// Picks the best fallback when primary fails: configured fallback if it has credentials (or doesn't require a key),
    /// otherwise auto-discovers any configured cloud provider key from `MiniBoxAIKeyVault` (Gemini -> OpenAI -> Anthropic -> OpenRouter).
    public nonisolated static func resolveUsableFallback(
        excluding primaryBackend: MiniBoxAIBackend,
        explicitFallback: MiniBoxAIProfile? = nil,
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> MiniBoxAIProfile? {
        let candidate = explicitFallback ?? activeFallbackProfile(defaults: defaults)
        if let candidate, candidate.backend != primaryBackend {
            if !candidate.backend.requiresAPIKey || candidate.resolvedAPIKey(defaults: defaults, environment: environment) != nil {
                return candidate
            }
        }

        // Auto-discover any configured cloud key in MiniBoxAIKeyVault as smart zero-config resilience
        let autoOrder: [MiniBoxAIBackend] = [.gemini, .grok, .openAI, .anthropic, .openRouter]
        for backend in autoOrder where backend != primaryBackend {
            if MiniBoxAIKeyVault.resolveKey(for: backend.vaultProvider, defaults: defaults, environment: environment) != nil {
                return MiniBoxAIProfile(backend: backend, model: backend.defaultModel, effort: .low)
            }
        }
        return nil
    }
}

// MARK: - Private Endpoints (M5 Max Flash over Tailscale/LAN, with this Mac's Splash as fallback)

/// Routing rules for inference servers on hardware the user owns. Only literal private addresses qualify:
/// a DNS name can resolve anywhere, so it never counts as private.
public enum MiniBoxPrivateEndpoint {
    static let prismRoutingKey = "minibox.prism.routingTable"
    /// Reasoning tokens count toward the limit, so a low limit can end an xhigh run before its answer starts.
    static let deepMaxTokens = 16_384

    public static func isPrivateHost(_ rawHost: String) -> Bool {
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        if host == "localhost" { return true }
        var v4 = in_addr()
        if inet_pton(AF_INET, host, &v4) == 1 {
            let address = UInt32(bigEndian: v4.s_addr)
            return address >> 24 == 127 || address >> 24 == 10
                || address >> 20 == 0xAC1 // 172.16.0.0/12
                || address >> 16 == 0xC0A8 // 192.168.0.0/16
                || address >> 22 == 0x191 // 100.64.0.0/10 (Tailscale)
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, host, &v6) == 1 else { return false }
        let bytes = withUnsafeBytes(of: &v6) { Array($0) }
        return bytes[0] & 0xFE == 0xFC || (bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1)
    }

    static func isLoopbackHost(_ rawHost: String) -> Bool {
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        return host == "localhost" || host == "::1" || (host.hasPrefix("127.") && isPrivateHost(host))
    }

    public static func isPrivate(_ endpointURL: String) -> Bool {
        guard let url = URL(string: endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil, let host = url.host else { return false }
        return isPrivateHost(host)
    }

    public static func isPrivate(_ profile: MiniBoxAIProfile) -> Bool {
        profile.backend.usesHTTP && !profile.backend.requiresAPIKey && isPrivate(profile.resolvedEndpointURL)
    }

    /// True for an OpenAI-compatible server on another private machine, such as the M5 Max.
    public static func isRemote(_ profile: MiniBoxAIProfile) -> Bool {
        guard profile.backend == .openAICompatible, isPrivate(profile),
              let host = URL(string: profile.resolvedEndpointURL)?.host else { return false }
        return !isLoopbackHost(host)
    }

    /// The preferred Flash server: an explicit private endpoint, or the remote private server in Prism's routes.
    /// Stored credentials stay attached to the exact endpoint they were saved for.
    public static func preferredFlashProfile(
        endpointOverride: String? = nil,
        defaults: UserDefaults = .standard
    ) -> MiniBoxAIProfile? {
        let table = defaults.data(forKey: prismRoutingKey)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let routes = ["summary", "audioBrief", "visual", "agent"].compactMap { key -> MiniBoxAIProfile? in
            guard let route = table[key] as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: route) else { return nil }
            return try? JSONDecoder().decode(MiniBoxAIProfile.self, from: data)
        }.filter { $0.backend == .openAICompatible }

        if let endpointOverride {
            guard isPrivate(endpointOverride) else { return nil }
            let profile = MiniBoxAIProfile(backend: .openAICompatible, endpointURL: endpointOverride)
            return routes.first { $0.resolvedEndpointURL == profile.resolvedEndpointURL } ?? profile
        }
        let remote = routes.filter(isRemote)
        return remote.first { $0.model.localizedCaseInsensitiveContains("flash") } ?? remote.first
    }

    /// This Mac's resident Splash model. It never inherits the remote server's credentials.
    public static func localSplash(replacing profile: MiniBoxAIProfile) -> MiniBoxAIProfile {
        MiniBoxAIProfile(backend: .splashLocal, model: "auto", effort: profile.effort, timeoutSeconds: profile.timeoutSeconds)
    }

    public static func fallbackMessage(
        from profile: MiniBoxAIProfile, to local: MiniBoxAIProfile, after failure: MiniBoxAIRunnerError?
    ) async -> String {
        let url = URL(string: profile.resolvedEndpointURL)
        let host = (url?.host ?? "HTTP") + (url?.port.map { ":\($0)" } ?? "")
        let source = profile.model.localizedCaseInsensitiveContains("flash") ? "M5 Max" : host
        var model = "Qwen4"
        if MiniBoxSplashTier.allCases.contains(where: { $0.endpointURL == local.resolvedEndpointURL }),
           await MiniBoxSplashTierManager.shared.preferredResidentEndpoint() == MiniBoxSplashTier.deep.endpointURL {
            model = "Qwen3.8"
        }
        // An ATS block is a MiniBox packaging fault. Never report it as an offline server.
        let state = if case .blockedByATS? = failure { "bloqueado pelo macOS (ATS -1022)" } else { "indisponível" }
        return "\(source) \(state) → usando M4 \(model) local"
    }

    /// Cloud candidate after both private servers failed. Respects the user's global fallback switch.
    public static func cloudFallback(
        replacing backend: MiniBoxAIBackend, explicit: MiniBoxAIProfile? = nil
    ) -> MiniBoxAIProfile? {
        guard explicit != nil || MiniBoxAIFallbackStore.activeFallbackProfile() != nil else { return nil }
        let candidate = MiniBoxAIFallbackStore.resolveUsableFallback(excluding: backend, explicitFallback: explicit)
        guard candidate?.backend == .splashLocal else { return candidate }
        // Local Splash already failed, so let the store pick the next usable provider.
        return MiniBoxAIFallbackStore.resolveUsableFallback(excluding: .splashLocal, explicitFallback: candidate)
    }

    /// A sleeping Mac or a closed Tailscale tunnel drops packets, so an HTTP request would wait for its whole timeout.
    public static func isReachable(_ endpointURL: String, timeout: Duration = .seconds(3)) async -> Bool {
        guard isPrivate(endpointURL), let url = URL(string: endpointURL), let host = url.host,
              let rawPort = UInt16(exactly: url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)),
              let port = NWEndpoint.Port(rawValue: rawPort) else { return false }
        let connection = NWConnection(
            host: NWEndpoint.Host(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))), port: port, using: .tcp
        )
        let (results, continuation) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: continuation.yield(true)
            case .waiting, .failed, .cancelled: continuation.yield(false)
            default: return
            }
            continuation.finish()
        }
        connection.start(queue: .global(qos: .userInitiated))
        let timer = Task {
            try await Task.sleep(for: timeout)
            continuation.yield(false)
            continuation.finish()
        }
        defer {
            timer.cancel()
            connection.cancel()
        }
        for await result in results { return result }
        return false
    }

    public static func supportsReasoningControls(model: String) -> Bool {
        ["qwen", "splash", "reasoning"].contains { model.localizedCaseInsensitiveContains($0) }
    }

    /// `enable_thinking` and the token limit are Splash extensions, so public providers never receive them by default.
    public static func applyThinking(
        _ profile: MiniBoxAIProfile, explicit: Bool = false, to payload: inout [String: Any]
    ) {
        let trusted = isPrivate(profile)
        if profile.effort == .off {
            if trusted || explicit { payload["chat_template_kwargs"] = ["enable_thinking": false] }
            return
        }
        payload["reasoning_effort"] = profile.effort.rawValue
        if trusted, profile.effort == .xhigh { payload["max_tokens"] = deepMaxTokens }
    }
}

// MARK: - Context Budget & Multimodal Vision Helpers

public enum MiniBoxContextBudget {
    public static let localMaxCharacters = 48_000
    public static let remoteMaxCharacters = 160_000

    public static func windowedText(_ text: String, maxCharacters: Int) -> (text: String, wasTruncated: Bool) {
        guard maxCharacters > 512, text.count > maxCharacters else {
            return (text, false)
        }
        let headCount = Int(Double(maxCharacters) * 0.70)
        let tailCount = max(128, maxCharacters - headCount - 96)
        let omitted = max(0, text.count - headCount - tailCount)
        let head = text.prefix(headCount)
        let tail = text.suffix(tailCount)
        let combined = "\(head)\n\n[... \(omitted) middle characters omitted to fit model context window ...]\n\n\(tail)"
        return (combined, true)
    }
}

public enum MiniBoxAIRunnerError: Error, LocalizedError, Sendable {
    case executableNotFound(String)
    case serverUnreachable(String)
    case blockedByATS(String)
    case missingAPIKey(String)
    case httpError(Int, String)
    case processFailed(Int32, String)
    case emptyResponse
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let bin):
            return "Harness CLI '\(bin)' not found on PATH."
        case .serverUnreachable(let url):
            return "Could not reach AI endpoint at \(url)."
        case .blockedByATS(let host):
            return "macOS blocked the HTTP connection to \(host) (App Transport Security, -1022). The server was not contacted."
        case .missingAPIKey(let provider):
            return "No API key configured for \(provider). Add it in MiniBox Settings → AI Providers or set its environment variable."
        case .httpError(let code, let body):
            return "HTTP \(code): \(body.prefix(240))"
        case .processFailed(let code, let stderr):
            return "Harness exited with code \(code): \(stderr.prefix(240))"
        case .emptyResponse:
            return "Model returned an empty response."
        case .cancelled:
            return "Request cancelled."
        }
    }

    /// True when the error indicates the primary endpoint/provider is offline or unconfigured and a fallback should be tried.
    public var shouldTriggerFallback: Bool {
        switch self {
        case .serverUnreachable, .blockedByATS, .executableNotFound:
            return true
        case .httpError(let code, _):
            return code >= 500 || code == 429 || code == 0
        case .missingAPIKey, .processFailed, .emptyResponse, .cancelled:
            return false
        }
    }
}

public struct MiniBoxAIChatResult: Sendable {
    public let text: String
    public let modelUsed: String
    public let profileUsed: MiniBoxAIProfile
    public let ttftMs: Int
    public let totalMs: Int
    public let usedFallback: Bool
    public let fallbackReason: String?

    public init(
        text: String,
        modelUsed: String,
        profileUsed: MiniBoxAIProfile,
        ttftMs: Int,
        totalMs: Int,
        usedFallback: Bool = false,
        fallbackReason: String? = nil
    ) {
        self.text = text
        self.modelUsed = modelUsed
        self.profileUsed = profileUsed
        self.ttftMs = ttftMs
        self.totalMs = totalMs
        self.usedFallback = usedFallback
        self.fallbackReason = fallbackReason
    }
}

// MARK: - Universal MiniBox AI Runner (Pure MiniBoxCore)

/// Shared, zero-dependency Swift 6 AI execution engine usable by EVERY MiniBox mini-app
/// (Prism, AudioBrief, Ticker, and future community mini-apps).
/// Supports all 12 Cloud/Local/CLI backends, 60s `/models` probe caching, 50ms stream throttling,
/// and transparent Local -> Cloud automatic fallback.
public actor MiniBoxAIRunner {
    public static let shared = MiniBoxAIRunner()

    private struct CachedModel {
        let modelID: String
        let fetchedAt: ContinuousClock.Instant
    }

    private var modelProbeCache: [String: CachedModel] = [:]
    private let modelProbeTTL: Duration = .seconds(60)
    private var unreachableUntil: [String: ContinuousClock.Instant] = [:]

    public init() {}

    public func invalidateModelCache(for endpointURL: String) {
        let key = endpointURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        modelProbeCache.removeValue(forKey: key)
    }

    /// Remembers an offline private server for 30 seconds so queued requests do not each wait for a timeout.
    private func privateServerIsReachable(_ base: String) async -> Bool {
        if let until = unreachableUntil[base], ContinuousClock.now < until { return false }
        let reachable = await MiniBoxPrivateEndpoint.isReachable(base)
        if !Task.isCancelled {
            unreachableUntil[base] = reachable ? nil : ContinuousClock.now + .seconds(30)
        }
        return reachable
    }

    public func probeModel(
        endpointURL: String = "http://127.0.0.1:8000/v1",
        bypassCache: Bool = false
    ) async -> String? {
        let base = endpointURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let direct = await probeSingleEndpoint(base, bypassCache: bypassCache) {
            return direct
        }
        if base == MiniBoxAIBackend.splashLocal.defaultEndpointURL {
            for candidate in MiniBoxAIBackend.discoveredSplashEndpoints() where candidate != base {
                if let detected = await probeSingleEndpoint(candidate, bypassCache: bypassCache) {
                    return detected
                }
            }
        }
        return nil
    }

    /// Resolves the active local Splash endpoint and resident model, falling back from the default
    /// `127.0.0.1:8000/v1` to live loopback Splash runtime lock files (e.g. `127.0.0.1:8001/v1`).
    public func resolveLiveSplash(
        requested: String = MiniBoxAIBackend.splashLocal.defaultEndpointURL,
        bypassCache: Bool = false
    ) async -> (endpoint: String, model: String)? {
        let base = requested.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let model = await probeSingleEndpoint(base, bypassCache: bypassCache) {
            return (base, model)
        }
        if base == MiniBoxAIBackend.splashLocal.defaultEndpointURL {
            for candidate in MiniBoxAIBackend.discoveredSplashEndpoints() where candidate != base {
                if let model = await probeSingleEndpoint(candidate, bypassCache: bypassCache) {
                    return (candidate, model)
                }
            }
        }
        return nil
    }

    private func probeSingleEndpoint(
        _ base: String,
        bypassCache: Bool
    ) async -> String? {
        if !bypassCache,
           let cached = modelProbeCache[base],
           ContinuousClock.now - cached.fetchedAt < modelProbeTTL {
            return cached.modelID
        }

        guard let url = URL(string: "\(base)/models") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0

        let session = Self.isPrivateHost(url) ? Self.localNoRedirectSession : URLSession.shared
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["data"] as? [[String: Any]],
              let firstID = list.first?["id"] as? String,
              !firstID.isEmpty else {
            modelProbeCache.removeValue(forKey: base)
            return nil
        }

        modelProbeCache[base] = CachedModel(modelID: firstID, fetchedAt: ContinuousClock.now)
        return firstID
    }

    /// Called only after reserving the local inference, so discovery and streaming use the same server.
    public func resolvedSplashProfile(_ profile: MiniBoxAIProfile) async throws -> MiniBoxAIProfile {
        var resolved = profile
        if let tier = MiniBoxSplashTier.from(profile: profile) {
            resolved.endpointURL = tier.endpointURL
            resolved.model = tier.defaultModelID
        } else if profile.model.isEmpty || profile.model == "auto" {
            let base = profile.resolvedEndpointURL
            let managed = MiniBoxSplashTier.allCases.contains { $0.endpointURL == base }
            if managed, let endpoint = await MiniBoxSplashTierManager.shared.preferredResidentEndpoint() {
                guard let model = await probeSingleEndpoint(endpoint, bypassCache: false) else {
                    throw MiniBoxAIRunnerError.serverUnreachable(endpoint)
                }
                resolved.endpointURL = endpoint
                resolved.model = model
            } else if let live = await resolveLiveSplash(requested: base, bypassCache: managed) {
                resolved.endpointURL = live.endpoint
                resolved.model = live.model
            } else {
                throw MiniBoxAIRunnerError.serverUnreachable(base)
            }
        }
        if resolved.resolvedEndpointURL != profile.resolvedEndpointURL {
            resolved.apiKey = ""
            resolved.apiKeyEnvVar = ""
        }
        try Task.checkCancellation()
        return resolved
    }

    /// Runs a raw `(systemPrompt, userPrompt)` completion through ANY configured provider with optional
    /// automatic fallback when the primary provider is offline. A remote private server falls back to this
    /// Mac's Splash before any cloud provider.
    ///
    /// - Parameters:
    ///   - reasoningEffort: Overrides the profile effort (`low`, `medium`, `high` or `xhigh`).
    ///   - enableThinking: `false` turns reasoning off and takes precedence over `reasoningEffort`.
    ///   - allowCloudFallback: `false` restricts both the primary and the fallback to private endpoints.
    ///   - privateFallback: Private server to try first. It keeps its own effort.
    public func complete(
        profile: MiniBoxAIProfile,
        systemPrompt: String,
        userPrompt: String,
        temperature: Double = 0.3,
        disableThinking: Bool = false,
        reasoningEffort: String? = nil,
        enableThinking: Bool? = nil,
        allowFallback: Bool = true,
        allowCloudFallback: Bool = true,
        explicitFallback: MiniBoxAIProfile? = nil,
        privateFallback: MiniBoxAIProfile? = nil,
        acceptsSplashModel: (@Sendable (String) -> Bool)? = nil,
        onStatus: (@Sendable (String) -> Void)? = nil,
        onPartial: (@Sendable (String) -> Void)? = nil
    ) async throws -> MiniBoxAIChatResult {
        if !allowCloudFallback {
            for candidate in [profile, privateFallback].compactMap({ $0 }) where !MiniBoxPrivateEndpoint.isPrivate(candidate) {
                throw MiniBoxAIRunnerError.serverUnreachable("\(candidate.backend.shortName) (somente servidores privados)")
            }
        }
        do {
            return try await executeOnce(
                profile: profile,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                temperature: temperature,
                disableThinking: disableThinking,
                reasoningEffort: reasoningEffort,
                enableThinking: enableThinking,
                usedFallback: false,
                fallbackReason: nil,
                acceptsSplashModel: acceptsSplashModel,
                onStatus: onStatus,
                onPartial: onPartial
            )
        } catch {
            try Task.checkCancellation()
            let runnerError = error as? MiniBoxAIRunnerError
            if case .cancelled? = runnerError { throw error }
            let isOffline = runnerError?.shouldTriggerFallback == true
            let local = privateFallback
                ?? (MiniBoxPrivateEndpoint.isRemote(profile) ? MiniBoxPrivateEndpoint.localSplash(replacing: profile) : nil)
            // Private-only callers have no other recovery, so any server failure moves them to this Mac.
            if allowFallback, let local, isOffline || !allowCloudFallback {
                let reason = await MiniBoxPrivateEndpoint.fallbackMessage(from: profile, to: local, after: runnerError)
                onStatus?(reason)
                do {
                    return try await executeOnce(
                        profile: local,
                        systemPrompt: systemPrompt,
                        userPrompt: userPrompt,
                        temperature: temperature,
                        disableThinking: disableThinking,
                        reasoningEffort: privateFallback == nil ? reasoningEffort : nil,
                        enableThinking: privateFallback == nil ? enableThinking : nil,
                        usedFallback: true,
                        fallbackReason: reason,
                        acceptsSplashModel: acceptsSplashModel,
                        onStatus: onStatus,
                        onPartial: onPartial
                    )
                } catch let localError {
                    try Task.checkCancellation()
                    guard allowCloudFallback else { throw localError }
                }
            }
            guard allowFallback, allowCloudFallback, MiniBoxSplashTier.from(profile: profile) == nil, isOffline,
                  let fallback = local == nil
                    ? MiniBoxAIFallbackStore.resolveUsableFallback(excluding: profile.backend, explicitFallback: explicitFallback)
                    : MiniBoxPrivateEndpoint.cloudFallback(replacing: profile.backend, explicit: explicitFallback) else {
                throw error
            }

            let reason = "\(profile.backend.shortName) unavailable → \(fallback.backend.shortName)"
            onStatus?("\(profile.backend.shortName) offline — switching to \(fallback.backend.shortName)…")
            return try await executeOnce(
                profile: fallback,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                temperature: temperature,
                disableThinking: disableThinking,
                usedFallback: true,
                fallbackReason: reason,
                onStatus: onStatus,
                onPartial: onPartial
            )
        }
    }

    private func executeOnce(
        profile: MiniBoxAIProfile,
        systemPrompt: String,
        userPrompt: String,
        temperature: Double,
        disableThinking: Bool,
        reasoningEffort: String? = nil,
        enableThinking: Bool? = nil,
        usedFallback: Bool,
        fallbackReason: String?,
        acceptsSplashModel: (@Sendable (String) -> Bool)? = nil,
        onStatus: (@Sendable (String) -> Void)?,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> MiniBoxAIChatResult {
        var effective = profile
        let requestedEffort = reasoningEffort.flatMap(MiniBoxAIEffort.init(rawValue:))
        if let requestedEffort {
            effective.effort = requestedEffort
        } else if enableThinking == true, effective.effort == .off {
            effective.effort = .low
        }
        let remotePrivate = MiniBoxPrivateEndpoint.isRemote(profile)
        if enableThinking == false || (disableThinking && (effective.backend.isLocal || remotePrivate)) {
            effective.effort = .off
        }
        if remotePrivate, await !privateServerIsReachable(effective.resolvedEndpointURL) {
            try Task.checkCancellation()
            throw MiniBoxAIRunnerError.serverUnreachable(effective.resolvedEndpointURL)
        }

        let splash = profile.backend == .splashLocal
        if splash {
            try await MiniBoxSplashTierManager.shared.beginInference(for: MiniBoxSplashTier.from(profile: profile), onStatus: onStatus)
        }
        defer { if splash { Task { await MiniBoxSplashTierManager.shared.endInference() } } }
        if splash {
            effective = try await resolvedSplashProfile(effective)
            guard acceptsSplashModel?(effective.model) != false else { throw MiniBoxAIRunnerError.cancelled }
        } else if effective.backend.usesHTTP && effective.backend != .anthropic
            && (effective.model.isEmpty || effective.model == "auto") {
            if let detected = await probeModel(endpointURL: effective.resolvedEndpointURL) {
                effective.model = detected
            } else if effective.backend.isLocal {
                throw MiniBoxAIRunnerError.serverUnreachable(effective.resolvedEndpointURL)
            } else {
                effective.model = effective.backend.defaultModel
            }
        }
        if !splash, MiniBoxPrivateEndpoint.isPrivate(effective), acceptsSplashModel?(effective.model) == false {
            throw MiniBoxAIRunnerError.serverUnreachable("\(effective.resolvedEndpointURL) (modelo não aceito)")
        }

        let startTime = ContinuousClock.now
        let (raw, ttftMs): (String, Int)

        switch effective.backend {
        case .splashLocal, .ollama, .lmStudio, .openAI, .gemini, .grok, .openRouter, .openAICompatible:
            let messages: [[String: Any]] = [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
            (raw, ttftMs) = try await runOpenAICompatibleStream(
                profile: effective,
                messages: messages,
                temperature: temperature,
                explicitThinking: requestedEffort != nil || enableThinking != nil,
                startTime: startTime,
                onStatus: onStatus,
                onPartial: onPartial
            )

        case .anthropic:
            let messages: [[String: Any]] = [
                ["role": "user", "content": userPrompt]
            ]
            (raw, ttftMs) = try await runAnthropicStream(
                profile: effective,
                system: systemPrompt,
                messages: messages,
                temperature: temperature,
                startTime: startTime,
                onStatus: onStatus,
                onPartial: onPartial
            )

        case .codexCLI:
            onStatus?("Running Codex CLI (\(effective.model))…")
            let workspace = try MiniBoxCodexWorkspace()
            defer { workspace.remove() }
            (raw, ttftMs) = try await runCLI(
                executable: "codex",
                argsBuilder: { outFile in
                    let effort = (effective.effort == .off) ? "low" : effective.effort.rawValue
                    var args = [
                        "exec", "--skip-git-repo-check", "--ephemeral",
                        "-o", outFile.path,
                        "-c", "model_reasoning_effort=\"\(effort)\""
                    ]
                    if !effective.model.isEmpty && effective.model != "default" && effective.model != "auto" {
                        args += ["-m", effective.model]
                    }
                    args.append("-")
                    return args
                },
                stdinPrompt: "\(systemPrompt)\n\n---\n\n\(userPrompt)",
                useOutputFile: true,
                workingDirectory: workspace.directory,
                startTime: startTime,
                onPartial: onPartial
            )

        case .claudeCLI:
            onStatus?("Running Claude CLI (\(effective.model))…")
            (raw, ttftMs) = try await runCLI(
                executable: "claude",
                argsBuilder: { _ in
                    var args = ["-p", "--output-format", "text", "--tools", "", "--append-system-prompt", systemPrompt]
                    if !effective.model.isEmpty && effective.model != "default" && effective.model != "auto" {
                        args += ["--model", effective.model]
                    }
                    return args
                },
                stdinPrompt: userPrompt,
                useOutputFile: false,
                startTime: startTime,
                onPartial: onPartial
            )

        case .antigravityCLI:
            onStatus?("Running Antigravity CLI (\(effective.model))…")
            let combinedPrompt = "\(systemPrompt)\n\n---\n\n\(userPrompt)"
            (raw, ttftMs) = try await runCLI(
                executable: "agy",
                argsBuilder: { _ in
                    var args = ["--output-format", "text", "--disable-slash-commands", "--sandbox"]
                    if !effective.model.isEmpty && effective.model != "default" && effective.model != "auto" {
                        args += ["--model", effective.model]
                    }
                    args.append("-p=\(combinedPrompt)")
                    return args
                },
                stdinPrompt: "",
                useOutputFile: false,
                startTime: startTime,
                onPartial: onPartial
            )

        case .piCLI:
            onStatus?("Running Pi CLI…")
            (raw, ttftMs) = try await runCLI(
                executable: "pi",
                argsBuilder: { _ in
                    var args = ["-p", "--no-session", "--no-tools", "--system-prompt", systemPrompt]
                    if !effective.model.isEmpty && effective.model != "default" && effective.model != "auto" {
                        args += ["--model", effective.model]
                    }
                    return args
                },
                stdinPrompt: userPrompt,
                useOutputFile: false,
                startTime: startTime,
                onPartial: onPartial
            )

        case .customCLI:
            onStatus?("Running custom CLI harness…")
            let cmd = effective.customCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cmd.isEmpty else {
                throw MiniBoxAIRunnerError.executableNotFound("customCommand not configured")
            }
            (raw, ttftMs) = try await runShellCommand(
                command: cmd,
                prompt: "\(systemPrompt)\n\n---\n\n\(userPrompt)",
                profile: effective,
                startTime: startTime,
                onPartial: onPartial
            )
        }

        let cleaned = Self.stripThinkBlocks(raw)
        guard !cleaned.isEmpty else {
            throw MiniBoxAIRunnerError.emptyResponse
        }
        return MiniBoxAIChatResult(
            text: cleaned,
            modelUsed: "\(effective.backend.shortName) · \(effective.model)",
            profileUsed: effective,
            ttftMs: ttftMs,
            totalMs: Self.elapsedMs(since: startTime),
            usedFallback: usedFallback,
            fallbackReason: fallbackReason
        )
    }

    // MARK: - OpenAI-Compatible SSE Stream

    private final class LocalNoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            // Security: private inference must never follow HTTP redirects to another host.
            completionHandler(nil)
        }
    }

    public static let localNoRedirectSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.httpCookieStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config, delegate: LocalNoRedirectDelegate(), delegateQueue: nil)
    }()

    private static func isPrivateHost(_ url: URL) -> Bool {
        url.host.map(MiniBoxPrivateEndpoint.isPrivateHost) ?? false
    }

    private func runOpenAICompatibleStream(
        profile: MiniBoxAIProfile,
        messages: [[String: Any]],
        temperature: Double,
        explicitThinking: Bool,
        startTime: ContinuousClock.Instant,
        onStatus: (@Sendable (String) -> Void)?,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> (String, Int) {
        let base = profile.resolvedEndpointURL
        guard !base.isEmpty, let url = URL(string: "\(base)/chat/completions") else {
            throw MiniBoxAIRunnerError.serverUnreachable(base)
        }

        let apiKey = profile.resolvedAPIKey()
        if profile.backend.requiresAPIKey && (apiKey == nil || apiKey?.isEmpty == true) {
            throw MiniBoxAIRunnerError.missingAPIKey(profile.backend.displayName)
        }

        let resolvedModel = profile.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || profile.model == "auto"
            ? profile.backend.defaultModel
            : profile.model.trimmingCharacters(in: .whitespacesAndNewlines)

        var payload: [String: Any] = [
            "model": resolvedModel,
            "stream": true,
            "temperature": temperature,
            "messages": messages
        ]

        let lower = resolvedModel.lowercased()
        let isReasoning = lower.hasPrefix("o1") || lower.hasPrefix("o3") || lower.hasPrefix("o4") || lower.hasPrefix("gpt-5")
        if profile.backend == .splashLocal {
            MiniBoxSplashTier.applyEffort(profile, to: &payload)
        } else if profile.backend == .openAICompatible,
                  explicitThinking || (MiniBoxPrivateEndpoint.isPrivate(profile)
                    && MiniBoxPrivateEndpoint.supportsReasoningControls(model: resolvedModel)) {
            MiniBoxPrivateEndpoint.applyThinking(profile, explicit: explicitThinking, to: &payload)
        } else if isReasoning && profile.effort != .off {
            payload["reasoning_effort"] = profile.effort == .xhigh ? "high" : profile.effort.rawValue
            payload.removeValue(forKey: "temperature")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = TimeInterval(max(15, profile.timeoutSeconds))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        if profile.backend == .openRouter {
            request.setValue("https://github.com/tyagow/minibox", forHTTPHeaderField: "HTTP-Referer")
            request.setValue("MiniBox", forHTTPHeaderField: "X-Title")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        let session = (profile.backend.isLocal || Self.isPrivateHost(url))
            ? Self.localNoRedirectSession
            : URLSession.shared
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            invalidateModelCache(for: base)
            let blocked = (error as? URLError)?.code == .appTransportSecurityRequiresSecureConnection
            throw blocked ? MiniBoxAIRunnerError.blockedByATS(base) : .serverUnreachable(base)
        }

        guard let http = response as? HTTPURLResponse else {
            invalidateModelCache(for: base)
            throw MiniBoxAIRunnerError.serverUnreachable(base)
        }

        if http.statusCode != 200 {
            invalidateModelCache(for: base)
            var errBody = ""
            for try await line in bytes.lines {
                errBody += line
                if errBody.count > 400 { break }
            }
            throw MiniBoxAIRunnerError.httpError(http.statusCode, errBody)
        }

        var accumulated = ""
        var ttftMs: Int?
        let flushInterval: Duration = .milliseconds(50)
        var lastFlush: ContinuousClock.Instant?
        var hasPending = false

        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { continue }
            let jsonPart = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if jsonPart == "[DONE]" { break }
            guard let data = jsonPart.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any],
                  let content = delta["content"] as? String,
                  !content.isEmpty else {
                continue
            }

            let now = ContinuousClock.now
            if ttftMs == nil {
                ttftMs = Self.elapsedMs(since: startTime)
                onStatus?("")
            }
            accumulated += content
            hasPending = true
            if lastFlush == nil || (now - lastFlush!) >= flushInterval {
                onPartial?(Self.stripThinkBlocks(accumulated))
                lastFlush = now
                hasPending = false
            }
        }
        if hasPending {
            onPartial?(Self.stripThinkBlocks(accumulated))
        }
        return (accumulated, ttftMs ?? Self.elapsedMs(since: startTime))
    }

    // MARK: - Anthropic Messages API SSE Stream

    private func runAnthropicStream(
        profile: MiniBoxAIProfile,
        system: String,
        messages: [[String: Any]],
        temperature: Double,
        startTime: ContinuousClock.Instant,
        onStatus: (@Sendable (String) -> Void)?,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> (String, Int) {
        let base = profile.resolvedEndpointURL
        let endpoint = base.hasSuffix("/messages") ? base : "\(base)/messages"
        guard let url = URL(string: endpoint) else {
            throw MiniBoxAIRunnerError.serverUnreachable(base)
        }
        guard let apiKey = profile.resolvedAPIKey(), !apiKey.isEmpty else {
            throw MiniBoxAIRunnerError.missingAPIKey(profile.backend.displayName)
        }

        let resolvedModel = profile.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || profile.model == "auto"
            ? MiniBoxAIBackend.anthropic.defaultModel
            : profile.model.trimmingCharacters(in: .whitespacesAndNewlines)

        let payload: [String: Any] = [
            "model": resolvedModel,
            "max_tokens": 4096,
            "stream": true,
            "temperature": temperature,
            "system": system,
            "messages": messages
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = TimeInterval(max(20, profile.timeoutSeconds))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        let session = (profile.backend.isLocal || Self.isPrivateHost(url))
            ? Self.localNoRedirectSession
            : URLSession.shared
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            throw MiniBoxAIRunnerError.serverUnreachable(base)
        }

        guard let http = response as? HTTPURLResponse else {
            throw MiniBoxAIRunnerError.serverUnreachable(base)
        }

        if http.statusCode != 200 {
            var errBody = ""
            for try await line in bytes.lines {
                errBody += line
                if errBody.count > 400 { break }
            }
            throw MiniBoxAIRunnerError.httpError(http.statusCode, errBody)
        }

        var accumulated = ""
        var ttftMs: Int?
        let flushInterval: Duration = .milliseconds(50)
        var lastFlush: ContinuousClock.Instant?
        var hasPending = false

        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { continue }
            let jsonPart = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let data = jsonPart.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = obj["type"] as? String else {
                continue
            }
            if type == "content_block_delta",
               let delta = obj["delta"] as? [String: Any],
               let text = delta["text"] as? String,
               !text.isEmpty {
                let now = ContinuousClock.now
                if ttftMs == nil {
                    ttftMs = Self.elapsedMs(since: startTime)
                    onStatus?("")
                }
                accumulated += text
                hasPending = true
                if lastFlush == nil || (now - lastFlush!) >= flushInterval {
                    onPartial?(Self.stripThinkBlocks(accumulated))
                    lastFlush = now
                    hasPending = false
                }
            } else if type == "message_stop" {
                break
            }
        }
        if hasPending {
            onPartial?(Self.stripThinkBlocks(accumulated))
        }
        return (accumulated, ttftMs ?? Self.elapsedMs(since: startTime))
    }

    // MARK: - CLI Subprocess Helpers

    private func resolveExecutable(_ name: String) throws -> String {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let dirs = envPath.split(separator: ":").map(String.init) + [
            "\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin",
            "\(home)/.nvm/versions/node/v22.0.0/bin", "/usr/bin"
        ]
        for dir in dirs {
            let candidate = "\(dir)/\(name)"
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        throw MiniBoxAIRunnerError.executableNotFound(name)
    }

    private func runCLI(
        executable: String,
        argsBuilder: (URL) -> [String],
        stdinPrompt: String,
        useOutputFile: Bool,
        workingDirectory: URL? = nil,
        startTime: ContinuousClock.Instant,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> (String, Int) {
        let bin = try resolveExecutable(executable)
        let outFile = (workingDirectory ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("minibox-ai-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: outFile) }

        let (code, stdout, stderr) = try await runProcess(
            executablePath: bin,
            arguments: argsBuilder(outFile),
            stdinText: stdinPrompt,
            environment: nil,
            workingDirectory: workingDirectory
        )
        guard code == 0 else {
            throw MiniBoxAIRunnerError.processFailed(code, stderr.isEmpty ? stdout : stderr)
        }
        let text: String
        if useOutputFile, let fileText = try? String(contentsOf: outFile, encoding: .utf8), !fileText.isEmpty {
            text = fileText
        } else {
            text = stdout
        }
        let ttft = Self.elapsedMs(since: startTime)
        onPartial?(Self.stripThinkBlocks(text))
        return (text, ttft)
    }

    private func runShellCommand(
        command: String,
        prompt: String,
        profile: MiniBoxAIProfile,
        startTime: ContinuousClock.Instant,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> (String, Int) {
        let promptFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-prompt-\(UUID().uuidString).txt")
        try prompt.write(to: promptFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: promptFile) }

        var env = ProcessInfo.processInfo.environment
        env["PRISM_PROMPT_FILE"] = promptFile.path
        env["PRISM_MODEL"] = profile.model
        env["PRISM_EFFORT"] = profile.effort.rawValue

        let (code, stdout, stderr) = try await runProcess(
            executablePath: "/bin/zsh",
            arguments: ["-lc", command],
            stdinText: prompt,
            environment: env
        )
        guard code == 0 else {
            throw MiniBoxAIRunnerError.processFailed(code, stderr.isEmpty ? stdout : stderr)
        }
        let ttft = Self.elapsedMs(since: startTime)
        onPartial?(Self.stripThinkBlocks(stdout))
        return (stdout, ttft)
    }

    private func runProcess(
        executablePath: String,
        arguments: [String],
        stdinText: String,
        environment: [String: String]?,
        workingDirectory: URL? = nil
    ) async throws -> (Int32, String, String) {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            if let workingDirectory {
                process.currentDirectoryURL = workingDirectory
            }
            if let environment {
                process.environment = environment
            }
            let stdinPipe = Pipe()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardInput = stdinPipe
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            process.terminationHandler = { proc in
                let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let outStr = String(data: outData, encoding: .utf8) ?? ""
                let errStr = String(data: errData, encoding: .utf8) ?? ""
                continuation.resume(returning: (proc.terminationStatus, outStr, errStr))
            }

            do {
                try process.run()
                let writer = stdinPipe.fileHandleForWriting
                _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
                if let data = stdinText.data(using: .utf8) {
                    DispatchQueue.global(qos: .userInitiated).async {
                        try? writer.write(contentsOf: data)
                        try? writer.close()
                    }
                } else {
                    try? writer.close()
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    public static func stripThinkBlocks(_ raw: String) -> String {
        var result = raw
        if let regex = try? NSRegularExpression(pattern: #"<think>[\s\S]*?</think>"#, options: [.caseInsensitive]) {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        if let openRange = result.range(of: "<think>", options: .caseInsensitive) {
            result = String(result[..<openRange.lowerBound])
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func elapsedMs(since start: ContinuousClock.Instant) -> Int {
        let dur = ContinuousClock.now - start
        return Int(dur.components.seconds * 1000 + dur.components.attoseconds / 1_000_000_000_000_000)
    }
}
