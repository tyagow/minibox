import Foundation
import MiniBoxCore
import Testing

@Suite("MiniBox Live Model Catalog")
struct ModelCatalogTests {
    @Test("Curated models cover every MiniBoxAIBackend with non-empty defaults")
    func curatedModelsCoverAllBackends() {
        for backend in MiniBoxAIBackend.allCases {
            let curated = MiniBoxModelCatalog.curatedModels(for: backend)
            #expect(!curated.isEmpty)
            #expect(!backend.defaultModel.isEmpty)
            #expect(!backend.suggestedModels.isEmpty)
        }
    }

    @Test("OpenAI parser filters chat/reasoning models and sorts newest first")
    func parseOpenAIModels() {
        let json = """
        {
          "data": [
            {"id": "text-embedding-3-large", "created": 1760000000},
            {"id": "whisper-1", "created": 1750000000},
            {"id": "gpt-4.1-mini", "created": 1740000000},
            {"id": "gpt-5.2", "created": 1770000000},
            {"id": "o4-mini", "created": 1765000000},
            {"id": "gpt-4o-realtime-preview", "created": 1769000000},
            {"id": "dall-e-3", "created": 1768000000}
          ]
        }
        """

        let models = MiniBoxModelCatalog.parseOpenAIModels(data: Data(json.utf8))
        let ids = models.map(\.id)
        #expect(ids == ["gpt-5.2", "o4-mini", "gpt-4.1-mini"])
        #expect(models.first?.isLive == true)
        #expect(models[1].badge == "Reasoning")
    }

    @Test("Anthropic parser preserves display names and newest-first order")
    func parseAnthropicModels() {
        let json = """
        {
          "data": [
            {"id": "claude-haiku-4-5", "display_name": "Claude Haiku 4.5", "created_at": "2026-01-10T00:00:00Z"},
            {"id": "claude-sonnet-4-6", "display_name": "Claude Sonnet 4.6", "created_at": "2026-06-15T00:00:00Z"},
            {"id": "claude-opus-4-6", "display_name": "Claude Opus 4.6", "created_at": "2026-05-01T00:00:00Z"}
          ]
        }
        """

        let models = MiniBoxModelCatalog.parseAnthropicModels(data: Data(json.utf8))
        #expect(models.map(\.id) == ["claude-sonnet-4-6", "claude-opus-4-6", "claude-haiku-4-5"])
        #expect(models.first?.displayName == "Claude Sonnet 4.6")
        #expect(models.first?.menuTitle.contains("Claude Sonnet 4.6") == true)
    }

    @Test("Gemini parser keeps generateContent gemini models, strips prefix, and ranks newest first")
    func parseGeminiModels() {
        let json = """
        {
          "models": [
            {"name": "models/text-embedding-004", "displayName": "Text Embedding", "supportedGenerationMethods": ["embedContent"]},
            {"name": "models/gemini-2.0-flash", "displayName": "Gemini 2.0 Flash", "supportedGenerationMethods": ["generateContent"]},
            {"name": "models/gemini-2.5-pro", "displayName": "Gemini 2.5 Pro", "supportedGenerationMethods": ["generateContent"]},
            {"name": "models/gemini-2.5-flash", "displayName": "Gemini 2.5 Flash", "supportedGenerationMethods": ["generateContent"]},
            {"name": "models/imagen-3.0-generate-002", "displayName": "Imagen 3", "supportedGenerationMethods": ["generateContent"]}
          ]
        }
        """

        let models = MiniBoxModelCatalog.parseGeminiModels(data: Data(json.utf8))
        #expect(models.map(\.id) == ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.0-flash"])
    }

    @Test("OpenRouter parser selects top vendors sorted newest first")
    func parseOpenRouterModels() {
        let json = """
        {
          "data": [
            {"id": "openai/gpt-4.1-mini", "name": "OpenAI: GPT-4.1 Mini", "created": 1740000000},
            {"id": "anthropic/claude-sonnet-4.6", "name": "Anthropic: Claude Sonnet 4.6", "created": 1775000000},
            {"id": "unknown-vendor/experimental-foo", "name": "Foo", "created": 1780000000},
            {"id": "google/gemini-2.5-flash", "name": "Google: Gemini 2.5 Flash", "created": 1760000000}
          ]
        }
        """

        let models = MiniBoxModelCatalog.parseOpenRouterModels(data: Data(json.utf8))
        #expect(models.map(\.id) == ["anthropic/claude-sonnet-4.6", "google/gemini-2.5-flash", "openai/gpt-4.1-mini"])
        #expect(models.first?.badge == "Anthropic")
    }

    @Test("Ollama and OpenAI-compatible parsers extract deduplicated local models")
    func parseLocalServerModels() {
        let ollamaJSON = """
        {
          "models": [
            {"name": "qwen3:8b"},
            {"name": "gemma3:12b"},
            {"name": "qwen3:8b"}
          ]
        }
        """
        let ollamaModels = MiniBoxModelCatalog.parseOllamaTags(data: Data(ollamaJSON.utf8))
        #expect(ollamaModels.map(\.id) == ["qwen3:8b", "gemma3:12b"])

        let splashJSON = """
        {
          "data": [
            {"id": "OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q4_K_M"},
            {"id": "local-fast-model"}
          ]
        }
        """
        let splashModels = MiniBoxModelCatalog.parseOpenAICompatibleModels(data: Data(splashJSON.utf8), badge: "Local")
        #expect(splashModels.count == 2)
        #expect(splashModels.first?.badge == "Local")
    }

    @Test("xAI Grok backend & vault configuration are wired with curated models and API base")
    func grokProviderConfiguration() {
        #expect(MiniBoxAIBackend.grok.vaultProvider == .grok)
        #expect(MiniBoxAIBackend.grok.defaultEndpointURL == "https://api.x.ai/v1")
        #expect(MiniBoxAIBackend.grok.defaultAPIKeyEnvVar == "XAI_API_KEY")
        #expect(MiniBoxAIBackend.grok.defaultModel == "grok-4")
        #expect(MiniBoxAIBackend.grok.requiresAPIKey == true)
        #expect(MiniBoxAIBackend.grok.usesHTTP == true)

        let curated = MiniBoxModelCatalog.curatedModels(for: .grok).map(\.id)
        #expect(curated.contains("grok-4"))
        #expect(curated.contains("grok-4-fast"))
        #expect(curated.contains("grok-3"))
        #expect(MiniBoxAIKeyProvider.grok.alternateEnvVars.contains("GROK_API_KEY"))
    }

    @Test("Antigravity CLI (agy) backend runs without an API key and exposes curated CLI models")
    func antigravityCLIConfiguration() {
        #expect(MiniBoxAIBackend.antigravityCLI.requiresAPIKey == false)
        #expect(MiniBoxAIBackend.antigravityCLI.usesHTTP == false)
        #expect(MiniBoxAIBackend.antigravityCLI.vaultProvider == nil)
        #expect(MiniBoxAIBackend.antigravityCLI.defaultModel == "gemini-4-neon-medium")
        let curated = MiniBoxModelCatalog.curatedModels(for: .antigravityCLI).map(\.id)
        #expect(curated.contains("gemini-4-neon-medium"))
        #expect(curated.contains("claude-opus-5-5-medium"))
    }

    @Test("MiniBoxMarkdownParser parses headings, GFM tables, checklists, lists, blockquotes and code blocks")
    func markdownParserHandlesRichCards() {
        let md = """
        # Revisão do post @partiu

        > Contexto curto do draft

        | Métrica | Valor |
        | --- | --- |
        | Engajamento | 4.8% |
        | Cliques | 312 |

        - [x] Revisar tom
        - [ ] Publicar agora

        - Ponto A
        - Ponto B

        ```swift
        let ok = true
        ```
        """
        let blocks = MiniBoxMarkdownParser.parse(md)
        #expect(blocks.contains(.heading(level: 1, text: "Revisão do post @partiu")))
        #expect(blocks.contains(.quote("Contexto curto do draft")))
        #expect(blocks.contains(.table(headers: ["Métrica", "Valor"], rows: [["Engajamento", "4.8%"], ["Cliques", "312"]])))
        #expect(blocks.contains(.checklist([.init(checked: true, text: "Revisar tom"), .init(checked: false, text: "Publicar agora")])))
        #expect(blocks.contains(.list(ordered: false, items: ["Ponto A", "Ponto B"])))
        #expect(blocks.contains(.code(language: "swift", code: "let ok = true")))
    }

    @Test("MiniBoxModelCatalog returns curated defaults immediately and handles CLI backends without HTTP")
    @MainActor
    func catalogCuratedAndCLIBehavior() async {
        let catalog = MiniBoxModelCatalog()
        let initial = catalog.state(for: .openAI)
        #expect(initial.source == .curated)
        #expect(!initial.models.isEmpty)

        let cliState = await catalog.refreshModels(for: .codexCLI)
        #expect(cliState.source == .curated)
        #expect(cliState.models.contains(where: { $0.id == "gpt-6-luna" }))
        #expect(catalog.preferredDefaultModel(for: .codexCLI) == "gpt-6-luna")
    }
}
