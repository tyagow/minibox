import AppKit
import Foundation
import MiniBoxCore
@testable import PrismTool
import SwiftUI
import Testing
import WebKit

// MARK: - Test Transport & Helpers

private final class MockImageHTTPTransport: MiniBoxImageHTTPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Int) async throws -> (Data, HTTPURLResponse)

    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    var requests: [URLRequest] {
        lock.withLock { recorded }
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let index = lock.withLock { () -> Int in
            let current = recorded.count
            recorded.append(request)
            return current
        }
        return try await handler(request, index)
    }

    static func response(
        url: URL,
        statusCode: Int,
        headers: [String: String] = ["Content-Type": "application/json"]
    ) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: headers)!
    }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [MiniBoxImageProgress] = []

    func append(_ progress: MiniBoxImageProgress) {
        lock.withLock { items.append(progress) }
    }

    var snapshot: [MiniBoxImageProgress] {
        lock.withLock { items }
    }
}

private enum ImageTestFixtures {
    // Minimal valid PNG magic-byte payload for deterministic offline tests
    static let samplePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D])
    // Minimal JPEG magic-byte payload
    static let sampleJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46])
    // Minimal mask PNG payload
    static let sampleMaskPNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0xAA, 0xBB, 0xCC, 0xDD])
}

// MARK: - Part 1: Veto Chat HTML & SVG Parser + Sandboxed Canvas Tests

@Suite("Chat HTML Live Rendering & Sandboxed Canvas")
@MainActor
struct ChatHTMLAndImageEngineHTMLTests {
    @Test("Recognizes html, htm, xhtml, uppercase, and prefixed fences as live HTML visuals")
    func parsesAllHTMLFenceVariants() {
        let variants = ["html", "HTML", "htm", "HTM", "xhtml", "html:index.html", "HTML:landing.html", "htm:card.htm"]
        for lang in variants {
            let markdown = "Veja:\n```\(lang)\n<div class=\"card\">Oi</div>\n```"
            let segments = PrismRichMarkdownParser.parse(markdown, isRunning: false)
            #expect(segments == [
                .prose("Veja:"),
                .visual(.html("<div class=\"card\">Oi</div>"))
            ], "Expected language '\(lang)' to parse as .visual(.html)")
        }

        let tildeMarkdown = "~~~html:demo.html\n<section>Tilde</section>\n~~~"
        #expect(PrismRichMarkdownParser.parse(tildeMarkdown, isRunning: false) == [
            .visual(.html("<section>Tilde</section>"))
        ])
    }

    @Test("Recognizes unlabeled fences containing HTML documents or style+layout markup")
    func parsesUnlabeledHTMLFencesWithoutFalsePositives() {
        let doctypeFence = "```\n<!DOCTYPE html>\n<html><body><h1>Dash</h1></body></html>\n```"
        #expect(PrismRichMarkdownParser.parse(doctypeFence, isRunning: false) == [
            .visual(.html("<!DOCTYPE html>\n<html><body><h1>Dash</h1></body></html>"))
        ])

        let htmlTagFence = "```\n  <html lang=\"pt-BR\"><body><p>Oi</p></body></html>\n```"
        #expect(PrismRichMarkdownParser.parse(htmlTagFence, isRunning: false) == [
            .visual(.html("  <html lang=\"pt-BR\"><body><p>Oi</p></body></html>"))
        ])

        let styleAndDivFence = "```\n<style>.box { color: #fff; }</style>\n<div class=\"box\">Card</div>\n```"
        #expect(PrismRichMarkdownParser.parse(styleAndDivFence, isRunning: false) == [
            .visual(.html("<style>.box { color: #fff; }</style>\n<div class=\"box\">Card</div>"))
        ])

        let styleAndSectionFence = "```\n<style>section { padding: 12px; }</style>\n<section>Hero</section>\n```"
        #expect(PrismRichMarkdownParser.parse(styleAndSectionFence, isRunning: false) == [
            .visual(.html("<style>section { padding: 12px; }</style>\n<section>Hero</section>"))
        ])

        let plainCodeFence = "```\nlet answer = 42\nprint(answer)\n```"
        #expect(PrismRichMarkdownParser.parse(plainCodeFence, isRunning: false) == [
            .codeBlock(language: nil, code: "let answer = 42\nprint(answer)")
        ])

        let xmlFence = "```xml\n<html><body>Not rendered</body></html>\n```"
        #expect(PrismRichMarkdownParser.parse(xmlFence, isRunning: false) == [
            .codeBlock(language: "xml", code: "<html><body>Not rendered</body></html>")
        ])
    }

    @Test("Extracts unfenced HTML documents out of prose while preserving prose before and after")
    func extractsUnfencedHTMLFromProse() {
        let doctypeHTML = "<!DOCTYPE html>\n<html lang=\"pt-BR\">\n<head><style>body{background:#0b0d12}</style></head>\n<body><h1>Redesign</h1><svg><circle r=\"4\"/></svg></body>\n</html>"
        let message = "Aqui está o redesign:\n\n\(doctypeHTML)\n\nVocê pode clicar nas abas acima."

        let segments = PrismRichMarkdownParser.parse(message, isRunning: false)
        #expect(segments == [
            .prose("Aqui está o redesign:"),
            .visual(.html(doctypeHTML)),
            .prose("Você pode clicar nas abas acima.")
        ])

        let htmlOnlyDoc = "<html><body><main>Painel</main></body></html>"
        let simpleMessage = "Segue a página:\n\(htmlOnlyDoc)"
        #expect(PrismRichMarkdownParser.parse(simpleMessage, isRunning: false) == [
            .prose("Segue a página:"),
            .visual(.html(htmlOnlyDoc))
        ])

        // Full HTML followed by trailing explanation should still preserve the trailing prose
        let leadingHTML = "\(htmlOnlyDoc)\n\nResumo técnico."
        #expect(PrismRichMarkdownParser.parse(leadingHTML, isRunning: false) == [
            .visual(.html(htmlOnlyDoc)),
            .prose("Resumo técnico.")
        ])
    }

    @Test("Preserves inline backtick HTML examples and SVG extraction")
    func preservesInlineCodeAndSVG() {
        let inlineExample = "Use `<html><body>teste</body></html>` para começar."
        #expect(PrismRichMarkdownParser.parse(inlineExample, isRunning: false) == [
            .prose(inlineExample)
        ])

        let svgFence = "```SVG:logo.svg\n<svg viewBox=\"0 0 24 24\"><rect width=\"24\" height=\"24\"/></svg>\n```"
        #expect(PrismRichMarkdownParser.parse(svgFence, isRunning: false) == [
            .visual(.svg("<svg viewBox=\"0 0 24 24\"><rect width=\"24\" height=\"24\"/></svg>"))
        ])

        let streamingUnclosed = "```html\n<div>carregando"
        #expect(PrismRichMarkdownParser.parse(streamingUnclosed, isRunning: true) == [
            .codeBlock(language: "html", code: "<div>carregando")
        ])
        #expect(PrismRichMarkdownParser.parse(streamingUnclosed, isRunning: false) == [
            .visual(.html("<div>carregando"))
        ])
    }

    @Test("Sandboxed canvas enables interactive HTML JS, blocks external nav, and wraps only fragments")
    func canvasPolicyWrappingAndPTBRToasts() {
        #expect(PrismVisualCanvasView.allowsContentJavaScript(for: .html("<div/>")))
        #expect(PrismVisualCanvasView.allowsContentJavaScript(for: .mermaid("graph LR; A-->B")))
        #expect(!PrismVisualCanvasView.allowsContentJavaScript(for: .svg("<svg/>")))

        var anchorComponents = URLComponents()
        anchorComponents.scheme = "about"
        anchorComponents.path = "blank"
        anchorComponents.fragment = "tab-2"
        #expect(PrismVisualCanvasView.navigationPolicy(for: URL(string: "about:blank")) == .allow)
        #expect(PrismVisualCanvasView.navigationPolicy(for: anchorComponents.url) == .allow)
        #expect(PrismVisualCanvasView.navigationPolicy(for: URL(string: "https://example.com")) == .cancel)
        #expect(PrismVisualCanvasView.navigationPolicy(for: URL(string: "http://127.0.0.1:8080")) == .cancel)
        #expect(PrismVisualCanvasView.navigationPolicy(for: URL(string: "file:///etc/passwd")) == .cancel)
        #expect(PrismVisualCanvasView.navigationPolicy(for: nil) == .cancel)

        let fullDoc = "<!DOCTYPE html><html><head><title>Custom</title></head><body><h1>Fiel</h1></body></html>"
        #expect(PrismVisualCanvasView.wrappedHTML(for: .html(fullDoc)) == fullDoc)

        let fragment = "<div class=\"kpi\">42</div>"
        let wrapped = PrismVisualCanvasView.wrappedHTML(for: .html(fragment))
        #expect(wrapped.contains("--mb-bg:"))
        #expect(wrapped.contains("color-scheme: dark"))
        #expect(wrapped.contains(fragment))

        #expect(PrismVisualCanvasView.copySourceToastTitle(for: .html("<div/>")) == "HTML copiado")
        #expect(PrismVisualCanvasView.copySourceToastTitle(for: .svg("<svg/>")) == "SVG copiado")
        #expect(PrismVisualCanvasView.copySourceToastTitle(for: .mermaid("graph LR; A-->B")) == "Diagrama copiado")
        #expect(PrismVisualCanvasView.copyImageToastTitle == "Imagem copiada")
    }

    @Test("Live HTML canvas mounts non-persistent WKWebView with interactive JS active")
    func liveHTMLCanvasExecutesSandboxedJS() async throws {
        _ = NSApplication.shared
        let interactiveHTML = """
        <!doctype html>
        <html>
          <body>
            <button id="tab" onclick="document.getElementById('out').textContent='ativo'">Trocar</button>
            <span id="out">inicial</span>
            <script>window.__interactiveReady = 1 + 1;</script>
          </body>
        </html>
        """
        let host = NSHostingView(rootView: PrismVisualCanvasView(artifact: .html(interactiveHTML)))
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 520, height: 320)
        host.layoutSubtreeIfNeeded()

        let canvas = try #require(find(WKWebView.self, in: host))
        #expect(!canvas.configuration.websiteDataStore.isPersistent)
        #expect(canvas.configuration.defaultWebpagePreferences.allowsContentJavaScript)

        for _ in 0..<150 where canvas.isLoading {
            try await Task.sleep(for: .milliseconds(20))
        }
        let result = try await canvas.evaluateJavaScript("window.__interactiveReady")
        #expect(result as? Int == 2)
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews {
            if let found = find(type, in: child) { return found }
        }
        return nil
    }
}

// MARK: - Part 2: Multi-Engine AI Image Backend Tests

@Suite("Multi-Engine AI Image Generation Backend")
struct ChatHTMLAndImageEngineBackendTests {
    private func makeIsolatedStore(
        env: [String: String] = [:],
        suiteID: String = UUID().uuidString
    ) throws -> (store: MiniBoxImageProviderStore, defaults: UserDefaults, suiteName: String, secrets: InMemoryMiniBoxImageSecretStorage) {
        let suiteName = "minibox.tests.image.\(suiteID)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let secrets = InMemoryMiniBoxImageSecretStorage()
        let store = MiniBoxImageProviderStore(
            defaults: defaults,
            secretStorage: secrets,
            environmentProvider: { env }
        )
        return (store, defaults, suiteName, secrets)
    }

    @Test("Catalog exposes all image models with accurate capabilities")
    func builtInCatalogMatchesSpec() throws {
        let ids = MiniBoxImageModel.catalog.map(\.id)
        #expect(ids == [
            "gemini-2.5-flash-image",
            "gemini-3.1-flash-image-preview",
            "gemini-3-pro-image-preview",
            "higgsfield/soul/v1.0/text-to-image",
            "flux-pro",
            "recraft",
            "ideogram",
            "antigravity",
            "gpt-image-1.5"
        ])

        let g25 = try #require(MiniBoxImageModel.model(id: "gemini-2.5-flash-image"))
        #expect(g25.provider == .gemini && g25.supportsEdit && g25.supportsMask && g25.maxRes == "2K" && !g25.supportsImageSizeConfig)

        let g31 = try #require(MiniBoxImageModel.model(id: "gemini-3.1-flash-image-preview"))
        #expect(g31.provider == .gemini && g31.supportsEdit && g31.supportsMask && g31.maxRes == "4K" && g31.supportsImageSizeConfig)

        let g3Pro = try #require(MiniBoxImageModel.model(id: "gemini-3-pro-image-preview"))
        #expect(g3Pro.provider == .gemini && g3Pro.supportsEdit && g3Pro.supportsMask && g3Pro.maxRes == "4K" && g3Pro.supportsImageSizeConfig)

        let soul = try #require(MiniBoxImageModel.model(id: "higgsfield/soul/v1.0/text-to-image"))
        #expect(soul.provider == .higgsfield && soul.supportsEdit)

        let openAI = try #require(MiniBoxImageModel.model(id: "gpt-image-1.5"))
        #expect(openAI.provider == .openAI && openAI.supportsEdit && openAI.supportsMask)
    }

    @Test("ProviderStore persists defaults and resolves credentials across Keychain, MiniBoxAI, and ENV")
    func storePersistenceAndCredentialResolution() throws {
        let env = [
            "GEMINI_API_KEY": "env-gemini-token",
            "HIGGSFIELD_API_KEY_ID": "env-hf-id",
            "HIGGSFIELD_API_KEY_SECRET": "env-hf-secret",
            "OPENAI_API_KEY": "env-openai-token"
        ]
        let ctx = try makeIsolatedStore(env: env)
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }

        // Defaults persistence under minibox.studio.* keys
        #expect(ctx.store.selectedModelID == "gemini-2.5-flash-image")
        #expect(ctx.store.selectedAspectRatio == .auto)

        ctx.store.selectedModelID = "gemini-3-pro-image-preview"
        ctx.store.selectedAspectRatio = .landscape16x9
        #expect(ctx.defaults.string(forKey: "minibox.studio.imageModel") == "gemini-3-pro-image-preview")
        #expect(ctx.defaults.string(forKey: "minibox.studio.aspectRatio") == "16:9")

        // Fallback to ENV when Keychain & MiniBoxAI are empty
        #expect(ctx.store.resolveCredentials(for: .gemini) == .apiKey("env-gemini-token"))
        #expect(ctx.store.credentialSource(for: .gemini) == .environment("GEMINI_API_KEY"))
        #expect(ctx.store.resolveCredentials(for: .higgsfield) == .higgsfield(keyID: "env-hf-id", keySecret: "env-hf-secret"))
        #expect(ctx.store.resolveCredentials(for: .openAI) == .apiKey("env-openai-token"))

        // Existing MiniBoxAIKeyVault key takes precedence over ENV
        ctx.defaults.set("vault-gemini-key", forKey: MiniBoxAIKeyProvider.gemini.storageKey)
        #expect(ctx.store.resolveCredentials(for: .gemini) == .apiKey("vault-gemini-key"))
        #expect(ctx.store.credentialSource(for: .gemini) == .miniBoxAI)

        // Existing MiniBoxAI fallback profile inline key is also honored for OpenAI
        let openAIProfile = MiniBoxAIProfile(backend: .openAI, model: "gpt-5.2-mini", apiKey: "profile-openai-key")
        ctx.defaults.set(try JSONEncoder().encode(openAIProfile), forKey: MiniBoxAIFallbackStore.profileKey)
        #expect(ctx.store.resolveCredentials(for: .openAI) == .apiKey("profile-openai-key"))
        #expect(ctx.store.credentialSource(for: .openAI) == .miniBoxAI)

        // Studio Keychain secret takes top precedence over MiniBoxAI and ENV
        ctx.store.setGeminiAPIKey("keychain-gemini-secret")
        ctx.store.setHiggsfieldCredentials(keyID: "kc-hf-id", keySecret: "kc-hf-secret")
        #expect(ctx.store.resolveCredentials(for: .gemini) == .apiKey("keychain-gemini-secret"))
        #expect(ctx.store.credentialSource(for: .gemini) == .keychain)
        #expect(ctx.store.resolveCredentials(for: .higgsfield) == .higgsfield(keyID: "kc-hf-id", keySecret: "kc-hf-secret"))

        // Redaction guarantees secrets never leak into logs/descriptions
        let geminiCreds = try #require(ctx.store.resolveCredentials(for: .gemini))
        let hfCreds = try #require(ctx.store.resolveCredentials(for: .higgsfield))
        #expect(!String(describing: geminiCreds).contains("keychain-gemini-secret"))
        #expect(!String(describing: hfCreds).contains("kc-hf-secret"))
        #expect(!String(reflecting: hfCreds).contains("kc-hf-id"))

        // Clearing removes stored secret and falls back cleanly
        ctx.store.clearCredentials(for: .gemini)
        #expect(ctx.store.resolveCredentials(for: .gemini) == .apiKey("vault-gemini-key"))
    }

    @Test("Gemini engine builds multimodal edit+mask+reference payload and parses image + text note")
    func geminiRequestEncodingAndResponseParsing() async throws {
        let ctx = try makeIsolatedStore()
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        ctx.store.setGeminiAPIKey("gemini-test-key")

        let model = try #require(MiniBoxImageModel.model(id: "gemini-3.1-flash-image-preview"))
        let req = MiniBoxImageEditRequest(
            prompt: "Troque o fundo por um estúdio obsidian",
            model: model,
            aspectRatio: .landscape16x9,
            resolution: .ultra4K,
            sourceImageData: ImageTestFixtures.sampleJPEG,
            maskImageData: ImageTestFixtures.sampleMaskPNG,
            referenceImages: [MiniBoxImageReference(data: ImageTestFixtures.samplePNG, mimeType: "image/png")]
        )

        let transport = MockImageHTTPTransport { request, _ in
            let responseJSON: [String: Any] = [
                "candidates": [
                    [
                        "content": [
                            "parts": [
                                ["text": "Iluminação ajustada com sucesso."],
                                [
                                    "inlineData": [
                                        "mimeType": "image/png",
                                        "data": ImageTestFixtures.samplePNG.base64EncodedString()
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
            let data = try JSONSerialization.data(withJSONObject: responseJSON)
            return (data, MockImageHTTPTransport.response(url: request.url!, statusCode: 200))
        }

        let engine = MiniBoxImageGenerationEngine(store: ctx.store, transport: transport, sleep: { _ in })
        let result = try await engine.generateOrEdit(req)

        #expect(result.imageData == ImageTestFixtures.samplePNG)
        #expect(result.mimeType == "image/png")
        #expect(result.provider == .gemini)
        #expect(result.modelID == "gemini-3.1-flash-image-preview")
        #expect(result.textNote == "Iluminação ajustada com sucesso.")

        let sent = try #require(transport.requests.first)
        #expect(sent.httpMethod == "POST")
        #expect(sent.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.1-flash-image-preview:generateContent")
        #expect(sent.value(forHTTPHeaderField: "x-goog-api-key") == "gemini-test-key")

        let body = try #require(sent.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let contents = try #require(json["contents"] as? [[String: Any]])
        let parts = try #require(contents.first?["parts"] as? [[String: Any]])
        #expect(parts.count == 4)
        #expect(parts[0]["text"] as? String == "Troque o fundo por um estúdio obsidian")
        #expect((parts[1]["inlineData"] as? [String: Any])?["mimeType"] as? String == "image/jpeg")
        #expect((parts[2]["inlineData"] as? [String: Any])?["mimeType"] as? String == "image/png")
        #expect((parts[3]["inlineData"] as? [String: Any])?["mimeType"] as? String == "image/png")

        let genConfig = try #require(json["generationConfig"] as? [String: Any])
        #expect(genConfig["responseModalities"] as? [String] == ["TEXT", "IMAGE"])
        let imageConfig = try #require(genConfig["imageConfig"] as? [String: Any])
        #expect(imageConfig["aspectRatio"] as? String == "16:9")
        #expect(imageConfig["imageSize"] as? String == "4K")

        // Gemini 2.5 Flash Image should NOT send `imageSize`
        let g25 = try #require(MiniBoxImageModel.model(id: "gemini-2.5-flash-image"))
        let g25Req = try MiniBoxImageGenerationEngine.buildGeminiRequest(
            MiniBoxImageEditRequest(prompt: "Logo minimalista", model: g25, aspectRatio: .square, resolution: .ultra4K),
            apiKey: "gemini-test-key"
        )
        let g25Body = try #require(g25Req.httpBody)
        let g25JSON = try #require(try JSONSerialization.jsonObject(with: g25Body) as? [String: Any])
        let g25ImageCfg = try #require((g25JSON["generationConfig"] as? [String: Any])?["imageConfig"] as? [String: Any])
        #expect(g25ImageCfg["aspectRatio"] as? String == "1:1")
        #expect(g25ImageCfg["imageSize"] == nil)
    }

    @Test("Higgsfield async engine submits, polls with bounded backoff, emits PT-BR progress, and downloads output")
    func higgsfieldAsyncLifecycleAndProgress() async throws {
        let ctx = try makeIsolatedStore()
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        ctx.store.setHiggsfieldCredentials(keyID: "hf-id-123", keySecret: "hf-secret-456")

        let model = try #require(MiniBoxImageModel.model(id: "higgsfield/soul/v1.0/text-to-image"))
        let progressRecorder = ProgressRecorder()

        let transport = MockImageHTTPTransport { request, index in
            let url = try #require(request.url)
            switch index {
            case 0:
                // Submit POST
                let payload = try JSONSerialization.data(withJSONObject: ["request_id": "req-soul-99"])
                return (payload, MockImageHTTPTransport.response(url: url, statusCode: 200))
            case 1:
                // Poll 1: queued
                let payload = try JSONSerialization.data(withJSONObject: ["status": "queued"])
                return (payload, MockImageHTTPTransport.response(url: url, statusCode: 200))
            case 2:
                // Poll 2: in_progress
                let payload = try JSONSerialization.data(withJSONObject: ["status": "in_progress"])
                return (payload, MockImageHTTPTransport.response(url: url, statusCode: 200))
            case 3:
                // Poll 3: completed with image URL
                let payload = try JSONSerialization.data(withJSONObject: [
                    "status": "completed",
                    "images": [["url": "https://cdn.higgsfield.ai/output/render-99.png"]]
                ])
                return (payload, MockImageHTTPTransport.response(url: url, statusCode: 200))
            default:
                // Image download GET
                return (
                    ImageTestFixtures.samplePNG,
                    MockImageHTTPTransport.response(url: url, statusCode: 200, headers: ["Content-Type": "image/png"])
                )
            }
        }

        let engine = MiniBoxImageGenerationEngine(
            store: ctx.store,
            transport: transport,
            pollTimeout: .seconds(120),
            sleep: { _ in }
        )

        let result = try await engine.generateOrEdit(
            MiniBoxImageEditRequest(
                prompt: "Retrato cinematográfico 35mm em estúdio",
                model: model,
                aspectRatio: .portrait9x16,
                sourceImageData: ImageTestFixtures.sampleJPEG
            ),
            onProgress: { progressRecorder.append($0) }
        )

        #expect(result.imageData == ImageTestFixtures.samplePNG)
        #expect(result.provider == .higgsfield)
        #expect(result.requestID == "req-soul-99")
        #expect(result.remoteImageURL?.absoluteString == "https://cdn.higgsfield.ai/output/render-99.png")

        let requests = transport.requests
        #expect(requests.count == 5)
        #expect(requests[0].httpMethod == "POST")
        #expect(requests[0].url?.absoluteString == "https://api.higgsfield.ai/higgsfield/soul/v1.0/text-to-image")
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Key hf-id-123:hf-secret-456")

        let submitBody = try #require(requests[0].httpBody)
        let submitJSON = try #require(try JSONSerialization.jsonObject(with: submitBody) as? [String: Any])
        #expect(submitJSON["prompt"] as? String == "Retrato cinematográfico 35mm em estúdio")
        #expect(submitJSON["aspect_ratio"] as? String == "9:16")
        #expect(submitJSON["image_base64"] as? String == ImageTestFixtures.sampleJPEG.base64EncodedString())

        #expect(requests[1].url?.absoluteString == "https://api.higgsfield.ai/requests/req-soul-99/status")
        #expect(requests[1].value(forHTTPHeaderField: "Authorization") == "Key hf-id-123:hf-secret-456")
        // CDN download must NOT leak Higgsfield API credentials
        #expect(requests[4].value(forHTTPHeaderField: "Authorization") == nil)

        let messages = progressRecorder.snapshot.map(\.message)
        #expect(messages.contains("Na fila…"))
        #expect(messages.contains("Renderizando no Higgsfield…"))
        #expect(messages.contains("Baixando imagem…"))

        // Verify bounded backoff stays strictly within 1.0s...2.5s
        for attempt in 0...15 {
            let delay = MiniBoxImageGenerationEngine.higgsfieldPollDelay(forAttempt: attempt)
            #expect(delay >= .seconds(1))
            #expect(delay <= .milliseconds(2500))
        }
    }

    @Test("Higgsfield returns clear PT-BR errors on 401, 404, 423, 503, timeout, and cancellation")
    func higgsfieldErrorsTimeoutAndCancellation() async throws {
        let ctx = try makeIsolatedStore()
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        ctx.store.setHiggsfieldCredentials(keyID: "bad-id", keySecret: "bad-secret")
        let fluxModel = try #require(MiniBoxImageModel.model(id: "flux-pro"))

        // 401 invalid credentials
        let transport401 = MockImageHTTPTransport { req, _ in
            (Data(), MockImageHTTPTransport.response(url: req.url!, statusCode: 401))
        }
        let engine401 = MiniBoxImageGenerationEngine(store: ctx.store, transport: transport401, sleep: { _ in })
        do {
            _ = try await engine401.generateOrEdit(MiniBoxImageEditRequest(prompt: "Teste", model: fluxModel))
            Issue.record("Expected 401 invalidCredentials error")
        } catch let err as MiniBoxImageGenerationError {
            #expect(err == .invalidCredentials(.higgsfield))
            #expect(err.localizedDescription == "Credenciais Higgsfield inválidas (verifique Key ID e Secret em open.higgsfield.ai)")
        }

        // 404 / 423 / 503
        for code in [404, 423, 503] {
            let transport = MockImageHTTPTransport { req, _ in
                (Data(), MockImageHTTPTransport.response(url: req.url!, statusCode: code))
            }
            let engine = MiniBoxImageGenerationEngine(store: ctx.store, transport: transport, sleep: { _ in })
            do {
                _ = try await engine.generateOrEdit(MiniBoxImageEditRequest(prompt: "Teste", model: fluxModel))
                Issue.record("Expected HTTP \(code) error")
            } catch let err as MiniBoxImageGenerationError {
                if case .httpError(let provider, let statusCode, _) = err {
                    #expect(provider == .higgsfield)
                    #expect(statusCode == code)
                } else {
                    Issue.record("Unexpected error: \(err)")
                }
            }
        }

        // Timeout (deterministic via virtual elapsed poll time)
        let foreverQueued = MockImageHTTPTransport { req, idx in
            let body: [String: Any] = idx == 0 ? ["id": "req-slow"] : ["status": "queued"]
            return (try JSONSerialization.data(withJSONObject: body), MockImageHTTPTransport.response(url: req.url!, statusCode: 200))
        }
        let timeoutEngine = MiniBoxImageGenerationEngine(
            store: ctx.store,
            transport: foreverQueued,
            pollTimeout: .seconds(5),
            sleep: { _ in }
        )
        do {
            _ = try await timeoutEngine.generateOrEdit(MiniBoxImageEditRequest(prompt: "Lento", model: fluxModel))
            Issue.record("Expected timeout error")
        } catch let err as MiniBoxImageGenerationError {
            #expect(err == .timedOut(provider: .higgsfield, seconds: 5))
        }

        // Cancellation during polling
        let cancelTransport = MockImageHTTPTransport { req, idx in
            let body: [String: Any] = idx == 0 ? ["request_id": "req-cancel"] : ["status": "in_progress"]
            return (try JSONSerialization.data(withJSONObject: body), MockImageHTTPTransport.response(url: req.url!, statusCode: 200))
        }
        let cancelEngine = MiniBoxImageGenerationEngine(
            store: ctx.store,
            transport: cancelTransport,
            sleep: { _ in throw CancellationError() }
        )
        do {
            _ = try await cancelEngine.generateOrEdit(MiniBoxImageEditRequest(prompt: "Cancelar", model: fluxModel))
            Issue.record("Expected cancelled error")
        } catch let err as MiniBoxImageGenerationError {
            #expect(err == .cancelled)
            #expect(err.localizedDescription == "Geração de imagem cancelada.")
        }
    }

    @Test("OpenAI engine supports JSON generation and multipart edit with source + mask")
    func openAIGenerationAndMultipartEdit() async throws {
        let ctx = try makeIsolatedStore()
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        ctx.store.setOpenAIAPIKey("openai-test-token")
        let model = try #require(MiniBoxImageModel.model(id: "gpt-image-1.5"))

        // 1. Text-to-image generation -> /v1/images/generations
        let genTransport = MockImageHTTPTransport { req, _ in
            let payload = try JSONSerialization.data(withJSONObject: [
                "data": [[
                    "b64_json": ImageTestFixtures.samplePNG.base64EncodedString(),
                    "revised_prompt": "Minimal obsidian studio scene"
                ]]
            ])
            return (payload, MockImageHTTPTransport.response(url: req.url!, statusCode: 200))
        }
        let genEngine = MiniBoxImageGenerationEngine(store: ctx.store, transport: genTransport, sleep: { _ in })
        let genResult = try await genEngine.generateOrEdit(
            MiniBoxImageEditRequest(prompt: "Ícone minimalista", model: model, aspectRatio: .landscape16x9, quality: "high")
        )
        #expect(genResult.imageData == ImageTestFixtures.samplePNG)
        #expect(genResult.textNote == "Minimal obsidian studio scene")

        let genReq = try #require(genTransport.requests.first)
        #expect(genReq.url?.absoluteString == "https://api.openai.com/v1/images/generations")
        #expect(genReq.value(forHTTPHeaderField: "Authorization") == "Bearer openai-test-token")
        let genBodyData = try #require(genReq.httpBody)
        let genBody = try #require(try JSONSerialization.jsonObject(with: genBodyData) as? [String: Any])
        #expect(genBody["model"] as? String == "gpt-image-1.5")
        #expect(genBody["size"] as? String == "1536x1024")
        #expect(genBody["quality"] as? String == "high")

        // 2. Image edit with source + mask -> /v1/images/edits (multipart/form-data)
        let editReq = try MiniBoxImageGenerationEngine.buildOpenAIEditRequest(
            MiniBoxImageEditRequest(
                prompt: "Remova o fundo",
                model: model,
                aspectRatio: .square,
                sourceImageData: ImageTestFixtures.samplePNG,
                maskImageData: ImageTestFixtures.sampleMaskPNG
            ),
            apiKey: "openai-test-token",
            boundary: "TestBoundary123"
        )
        #expect(editReq.url?.absoluteString == "https://api.openai.com/v1/images/edits")
        #expect(editReq.value(forHTTPHeaderField: "Authorization") == "Bearer openai-test-token")
        #expect(editReq.value(forHTTPHeaderField: "Content-Type") == "multipart/form-data; boundary=TestBoundary123")

        let multipart = try #require(editReq.httpBody)
        let asciiView = String(decoding: multipart, as: UTF8.self)
        #expect(asciiView.contains("name=\"model\"\r\n\r\ngpt-image-1.5"))
        #expect(asciiView.contains("name=\"prompt\"\r\n\r\nRemova o fundo"))
        #expect(asciiView.contains("name=\"size\"\r\n\r\n1024x1024"))
        #expect(asciiView.contains("name=\"image\"; filename=\"source.png\""))
        #expect(asciiView.contains("name=\"mask\"; filename=\"mask.png\""))
        #expect(multipart.range(of: ImageTestFixtures.samplePNG) != nil)
        #expect(multipart.range(of: ImageTestFixtures.sampleMaskPNG) != nil)
    }

    @Test("1-click connection test verifies credentials cleanly without generation calls")
    func connectionTestAcrossAllProviders() async throws {
        let ctx = try makeIsolatedStore()
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }

        // Missing credentials -> zero network calls
        let emptyTransport = MockImageHTTPTransport { req, _ in
            Issue.record("Unexpected network request when credentials are missing: \(req.url?.absoluteString ?? "")")
            return (Data(), MockImageHTTPTransport.response(url: req.url!, statusCode: 500))
        }
        let emptyEngine = MiniBoxImageGenerationEngine(store: ctx.store, transport: emptyTransport, sleep: { _ in })
        let missingGemini = await emptyEngine.testConnection(for: .gemini)
        #expect(!missingGemini.isConnected)
        #expect(emptyTransport.requests.isEmpty)

        // Valid credentials for all 3 providers
        ctx.store.setGeminiAPIKey("valid-gem")
        ctx.store.setHiggsfieldCredentials(keyID: "valid-hf-id", keySecret: "valid-hf-sec")
        ctx.store.setOpenAIAPIKey("valid-oai")

        let okTransport = MockImageHTTPTransport { req, _ in
            let url = try #require(req.url)
            if url.host() == "api.higgsfield.ai" {
                // Synthetic health-check ID returns 404 when auth succeeds
                return (Data(), MockImageHTTPTransport.response(url: url, statusCode: 404))
            }
            return (Data("{}".utf8), MockImageHTTPTransport.response(url: url, statusCode: 200))
        }
        let okEngine = MiniBoxImageGenerationEngine(store: ctx.store, transport: okTransport, sleep: { _ in })

        let gemStatus = await okEngine.testConnection(for: .gemini)
        let hfStatus = await okEngine.testConnection(for: .higgsfield)
        let oaiStatus = await okEngine.testConnection(for: .openAI)

        #expect(gemStatus.isConnected && gemStatus.httpStatus == 200)
        #expect(hfStatus.isConnected && hfStatus.httpStatus == 404)
        #expect(oaiStatus.isConnected && oaiStatus.httpStatus == 200)

        // All 3 connection tests used lightweight GET requests (no POST generation charge)
        #expect(okTransport.requests.allSatisfy { $0.httpMethod == "GET" })
    }
}
