import Foundation

public enum AudioBriefGeneratorError: Error, LocalizedError, Sendable {
    case emptyInput
    case serverUnreachable(String)
    case httpError(Int, String)
    case emptyResponse
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "No text provided to summarize."
        case .serverUnreachable(let url):
            return "Splash local server is unreachable at \(url)."
        case .httpError(let code, let body):
            return "Splash returned HTTP \(code): \(body.prefix(200))"
        case .emptyResponse:
            return "The model returned an empty spoken briefing."
        case .cancelled:
            return "Briefing generation cancelled."
        }
    }
}

public struct AudioBriefGenerationResult: Equatable, Sendable {
    public let script: String
    public let languageCode: String
    public let estimatedSeconds: Int
    public let modelID: String
    public let latencyMs: Int
    public let usedFallback: Bool

    public init(
        script: String,
        languageCode: String,
        estimatedSeconds: Int,
        modelID: String,
        latencyMs: Int,
        usedFallback: Bool
    ) {
        self.script = script
        self.languageCode = languageCode
        self.estimatedSeconds = estimatedSeconds
        self.modelID = modelID
        self.latencyMs = latencyMs
        self.usedFallback = usedFallback
    }
}

public enum AudioBriefPromptBuilder {
    public static func prefersPortuguese(
        languageCode: String,
        languageMode: AudioBriefLanguageMode
    ) -> Bool {
        switch languageMode {
        case .portugueseBR:
            return true
        case .englishUS:
            return false
        case .auto:
            return languageCode.lowercased().hasPrefix("pt")
        }
    }

    public static func systemPrompt(
        targetSeconds: Int,
        languageCode: String,
        languageMode: AudioBriefLanguageMode = .auto
    ) -> String {
        let preset = AudioBriefLengthPreset.nearest(to: targetSeconds)
        let minWords = preset.wordRange.lowerBound
        let maxWords = preset.wordRange.upperBound

        if prefersPortuguese(languageCode: languageCode, languageMode: languageMode) {
            return """
            Você é o AudioBrief, um colega direto fazendo um resumo falado de \(preset.rawValue) segundos em voz alta para o ouvinte descansar os olhos.
            Idioma obrigatório: responda EXCLUSIVAMENTE em português do Brasil (PT-BR) natural e conversacional, mesmo que o texto original esteja em inglês ou misture termos técnicos.
            PROIBIDO alternar para inglês no meio da resposta ou escrever frases em inglês — traduza e adapte siglas e termos técnicos para soar natural quando falado em português brasileiro.

            Regras estritas de áudio falado:
            - Escreva entre \(minWords) e \(maxWords) palavras (cerca de \(preset.rawValue) segundos falados).
            - Escreva APENAS frases fluidas e naturais feitas para leitura em voz neural.
            - NUNCA use Markdown, asteriscos, crases, hashtags, listas com marcadores, numeração, blocos de código ou URLs.
            - NUNCA comece com prefixos robóticos como "TL;DR:", "Resumo:", "Briefing:" ou "Aqui está o resumo".
            - Vá direto para a conclusão principal e depois conecte os 2 ou 3 fatos, números, decisões ou próximos passos mais relevantes em tom calmo e claro.
            - Escreva símbolos, barras e números de forma que soem naturais ao serem falados em voz alta.
            """
        }

        let languageGuidance: String
        switch languageMode {
        case .portugueseBR:
            languageGuidance = "Respond ONLY in natural, conversational Brazilian Portuguese (PT-BR)."
        case .englishUS:
            languageGuidance = "Respond ONLY in natural, conversational American English (en-US), even if the source text is in Portuguese or another language."
        case .auto:
            if languageCode.lowercased().hasPrefix("en") {
                languageGuidance = "Respond in natural English, matching the input's language."
            } else {
                languageGuidance = "Respond in the exact same language as the input text."
            }
        }

        return """
        You are AudioBrief, a sharp colleague giving a crisp \(preset.rawValue)-second spoken briefing aloud so the listener can rest their eyes.
        \(languageGuidance)

        Strict spoken-audio rules:
        - Target \(minWords) to \(maxWords) words (about \(preset.rawValue) seconds spoken aloud).
        - Write ONLY smooth, breathable spoken sentences meant for neural text-to-speech.
        - NEVER use Markdown, asterisks, backticks, hashes, bullet points, numbered lists, code blocks, or URLs.
        - NEVER open with robotic prefixes like "TL;DR:", "Summary:", "Briefing:", "Resumo:", or "Here is a summary".
        - Lead immediately with the core takeaway, then weave in the 2 or 3 highest-signal facts, numbers, decisions, or next steps in a calm, clear voice.
        - Write awkward symbols, slashes, or acronyms in a way that sounds natural when spoken aloud.
        """
    }

    public static func userPrompt(
        for text: String,
        languageCode: String = "en-US",
        languageMode: AudioBriefLanguageMode = .auto
    ) -> String {
        let capped = text.count > 16_000 ? String(text.prefix(16_000)) + "\n[truncated]" : text
        if prefersPortuguese(languageCode: languageCode, languageMode: languageMode) {
            return """
            Resuma o texto abaixo em um briefing falado natural, 100% em português do Brasil (PT-BR), sem nenhuma frase em inglês:

            \"\"\"
            \(capped)
            \"\"\"
            """
        }
        return """
        Condense the following text into a natural spoken briefing:

        \"\"\"
        \(capped)
        \"\"\"
        """
    }

    /// Detects when a model code-switched into English while Brazilian Portuguese was required.
    public static func hasEnglishDrift(in text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 24 else { return false }
        let detected = AudioBriefLanguageDetector.detectLanguageCode(for: trimmed).lowercased()
        if detected.hasPrefix("en") {
            return true
        }
        // Catch hybrid code-switching ("A versão quatro ponto um finally lets the agent finish...")
        let tokens = trimmed.lowercased().split { !$0.isLetter && $0 != "'" }.map(String.init)
        let englishFunctionWords: Set<String> = [
            "the", "and", "that", "this", "with", "from", "into", "your", "their",
            "which", "when", "where", "while", "because", "through", "without",
            "lets", "adds", "uses", "makes", "keeps", "prevents", "finally",
            "properly", "instead", "before", "after", "between", "should", "would", "could"
        ]
        let englishHits = tokens.reduce(into: 0) { count, token in
            if englishFunctionWords.contains(token) { count += 1 }
        }
        return englishHits >= 3
    }

    public static func portugueseRepairSystemPrompt(targetSeconds: Int) -> String {
        let preset = AudioBriefLengthPreset.nearest(to: targetSeconds)
        return """
        Você é um revisor de áudio falado em português do Brasil (PT-BR).
        Traduza e reescreva integralmente o roteiro recebido para português do Brasil natural e fluido (\(preset.wordRange.lowerBound) a \(preset.wordRange.upperBound) palavras).
        PROIBIDO manter frases ou conectivos em inglês. Sem Markdown, sem listas, sem prefixos. Retorne APENAS o texto falado final em PT-BR.
        """
    }
}

public actor AudioBriefGenerator {
    public static let shared = AudioBriefGenerator()

    private struct CachedModel {
        let modelID: String
        let fetchedAt: ContinuousClock.Instant
    }

    private var modelCache: [String: CachedModel] = [:]
    private let modelCacheTTL: Duration = .seconds(60)

    public init() {}

    /// Probes `<endpointURL>/models` and returns the first advertised local model ID (cached for 60s).
    public func probeModel(
        endpointURL: String = AudioBriefConfigStore.defaultEndpointURL,
        bypassCache: Bool = false
    ) async -> String? {
        let base = normalizedBaseURL(endpointURL)
        if !bypassCache,
           let cached = modelCache[base],
           ContinuousClock.now - cached.fetchedAt < modelCacheTTL {
            return cached.modelID
        }

        guard let url = URL(string: "\(base)/models") else { return nil }

        var req = URLRequest(url: url)
        req.timeoutInterval = 2.5

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["data"] as? [[String: Any]],
              let firstID = list.first?["id"] as? String,
              !firstID.isEmpty else {
            modelCache.removeValue(forKey: base)
            return nil
        }
        modelCache[base] = CachedModel(modelID: firstID, fetchedAt: ContinuousClock.now)
        return firstID
    }

    /// Condenses long text into a crisp ~25–40s spoken briefing via ANY configured AI provider
    /// (OpenAI, Anthropic, Gemini, OpenRouter, Ollama, LM Studio, Splash Local, Codex CLI, Claude CLI, Pi CLI, Custom).
    public func generateBriefing(
        from text: String,
        profile: PrismProfile? = nil,
        endpointURL: String = AudioBriefConfigStore.defaultEndpointURL,
        targetSeconds: Int = AudioBriefConfigStore.defaultTargetSeconds,
        rate: Float = AudioBriefConfigStore.defaultRate,
        languageMode: AudioBriefLanguageMode = .auto,
        onStatus: (@Sendable (String) -> Void)? = nil
    ) async throws -> AudioBriefGenerationResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AudioBriefGeneratorError.emptyInput
        }

        let targetLanguage = languageMode.resolveLanguageCode(for: trimmed)
        var effectiveProfile: PrismProfile
        if let profile {
            effectiveProfile = profile
        } else {
            effectiveProfile = await MainActor.run { PrismConfigStore.shared.routing.audioBrief }
            // Preserve custom endpoint override when using local Splash
            let customEP = normalizedBaseURL(endpointURL)
            if effectiveProfile.backend == .splashLocal,
               customEP != normalizedBaseURL(AudioBriefConfigStore.defaultEndpointURL) {
                effectiveProfile.endpointURL = customEP
            }
        }

        let systemPrompt = AudioBriefPromptBuilder.systemPrompt(
            targetSeconds: targetSeconds,
            languageCode: targetLanguage,
            languageMode: languageMode
        )
        let budgetChars = effectiveProfile.backend.isLocal ? 28_000 : 120_000
        let budgeted = PrismContextBudget.windowedText(trimmed, maxCharacters: budgetChars)
        let userPrompt = AudioBriefPromptBuilder.userPrompt(
            for: budgeted.text,
            languageCode: targetLanguage,
            languageMode: languageMode
        )

        let startTime = ContinuousClock.now
        onStatus?("Condensing with \(effectiveProfile.backend.shortName)…")

        let rawText: String
        let modelUsed: String
        do {
            let result = try await PrismHarnessRunner.shared.runRawChat(
                profile: effectiveProfile,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                temperature: 0.35,
                disableThinking: true,
                onStatus: onStatus
            )
            rawText = result.text
            modelUsed = result.modelUsed
        } catch is CancellationError {
            throw AudioBriefGeneratorError.cancelled
        } catch let runnerErr as PrismRunnerError {
            switch runnerErr {
            case .serverUnreachable(let url):
                throw AudioBriefGeneratorError.serverUnreachable(url)
            case .httpError(let code, let body):
                throw AudioBriefGeneratorError.httpError(code, body)
            case .emptyResponse:
                throw AudioBriefGeneratorError.emptyResponse
            case .cancelled:
                throw AudioBriefGeneratorError.cancelled
            default:
                throw AudioBriefGeneratorError.httpError(0, runnerErr.localizedDescription)
            }
        }

        var cleaned = AudioBriefSanitizer.cleanForSpeech(rawText)
        guard !cleaned.isEmpty else {
            throw AudioBriefGeneratorError.emptyResponse
        }

        if AudioBriefPromptBuilder.prefersPortuguese(languageCode: targetLanguage, languageMode: languageMode),
           AudioBriefPromptBuilder.hasEnglishDrift(in: cleaned) {
            onStatus?("Ajustando idioma para PT-BR…")
            if let repaired = try? await PrismHarnessRunner.shared.runRawChat(
                profile: effectiveProfile,
                systemPrompt: AudioBriefPromptBuilder.portugueseRepairSystemPrompt(targetSeconds: targetSeconds),
                userPrompt: "Reescreva integralmente em português do Brasil natural:\n\n\(cleaned)",
                temperature: 0.2,
                disableThinking: true,
                onStatus: onStatus
            ) {
                let candidate = AudioBriefSanitizer.cleanForSpeech(repaired.text)
                if !candidate.isEmpty {
                    cleaned = candidate
                }
            }
        }

        let outputLanguage: String
        switch languageMode {
        case .portugueseBR:
            outputLanguage = "pt-BR"
        case .englishUS:
            outputLanguage = "en-US"
        case .auto:
            outputLanguage = cleaned.count >= 24
                ? AudioBriefLanguageDetector.detectLanguageCode(for: cleaned)
                : targetLanguage
        }
        let estimatedSeconds = AudioBriefSanitizer.estimateDurationSeconds(for: cleaned, rate: rate)

        return AudioBriefGenerationResult(
            script: cleaned,
            languageCode: outputLanguage,
            estimatedSeconds: estimatedSeconds,
            modelID: modelUsed,
            latencyMs: Self.elapsedMs(since: startTime),
            usedFallback: false
        )
    }

    /// Creates an instant clean spoken excerpt when local Splash is offline or bypassed.
    public nonisolated func makeFallbackBriefing(
        from text: String,
        targetSeconds: Int = AudioBriefConfigStore.defaultTargetSeconds,
        rate: Float = AudioBriefConfigStore.defaultRate,
        languageMode: AudioBriefLanguageMode = .auto
    ) -> AudioBriefGenerationResult {
        let preset = AudioBriefLengthPreset.nearest(to: targetSeconds)
        let excerpt = AudioBriefSanitizer.fallbackExcerpt(from: text, maxWords: preset.wordRange.upperBound)
        let language = languageMode.resolveLanguageCode(for: excerpt.isEmpty ? text : excerpt)
        let estimated = AudioBriefSanitizer.estimateDurationSeconds(for: excerpt, rate: rate)
        return AudioBriefGenerationResult(
            script: excerpt,
            languageCode: language,
            estimatedSeconds: estimated,
            modelID: "Direct Excerpt",
            latencyMs: 1,
            usedFallback: true
        )
    }

    private func normalizedBaseURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? AudioBriefConfigStore.defaultEndpointURL : trimmed
        return base.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func elapsedMs(since start: ContinuousClock.Instant) -> Int {
        let elapsed = start.duration(to: .now)
        let seconds = Double(elapsed.components.seconds)
        let atto = Double(elapsed.components.attoseconds) / 1e18
        return max(1, Int(((seconds + atto) * 1000.0).rounded()))
    }
}
