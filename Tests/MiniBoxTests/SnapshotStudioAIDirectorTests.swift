import CoreGraphics
import Foundation
import ImageIO
import MiniBoxCore
@testable import SnapShotTool
import Testing

struct SnapshotStudioAIDirectorTests {
    private typealias Director = SnapshotStudioAIDirector
    private typealias Generator = SnapshotStudioImageGenerator
    private typealias JSON = [String: Any]

    @Test @MainActor func discoveryAndSelection() throws {
        let name = "minibox.test.studio.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let vault = MiniBoxAIKeyVault(defaults: defaults)
        vault.setSavedKey("fixture", for: .anthropic)
        SnapshotStudioProviderCatalog.saveSelection(backend: .gemini, model: "gemini-2.5-pro", defaults: defaults)
        #expect(SnapshotStudioProviderCatalog.selectedBackend(defaults: defaults) == .gemini)
        let live = ["http://127.0.0.1:8123/v1", "http://127.0.0.1:8124/v1"]
        let options = SnapshotStudioProviderCatalog.options(
            vault: vault, defaults: defaults, splash: live, environment: ["GOOGLE_API_KEY": "fixture"]
        ) { $0 == "codex" }
        #expect(options.filter(\.isConfigured).map(\.backend) == [.splashLocal, .splashLocal, .gemini, .anthropic, .codexCLI])
        #expect(options.prefix(5).map(\.backend) == options.filter(\.isConfigured).map(\.backend))
        #expect(options.prefix(2).map(\.endpointURL) == live)
        #expect(Set(options.map(\.id)).count == options.count)
        let gemini = try #require(options.first { $0.backend == .gemini })
        #expect(gemini.profile.model == "gemini-2.5-pro")
        #expect(gemini.models == MiniBoxModelCatalog.curatedModels(for: .gemini))
        #expect(gemini.supportsImageGen && gemini.supportsVision)
        #expect(gemini.allowsImageGeneration(selected: .gemini, input: "Edite esta imagem em aquarela"))
        #expect(!gemini.allowsImageGeneration(selected: nil, input: "Gere uma imagem"))
        #expect(!gemini.allowsImageGeneration(selected: .splashLocal, input: "Gere uma imagem"))
        #expect(!gemini.allowsImageGeneration(selected: .gemini, input: "Não gere uma imagem"))
        #expect(!gemini.allowsImageGeneration(selected: .gemini, input: "Transforme em diagrama"))
        #expect(!options[0].allowsImageGeneration(selected: .splashLocal, input: "Gere uma imagem"))
        #expect(!options.flatMap(\.models).contains { SnapshotStudioProviderOption.isImageModel($0.id) })
        #expect(options.first { $0.backend == .codexCLI }?.supportsVision == false)
        let offline = SnapshotStudioProviderCatalog.options(
            vault: vault, defaults: defaults, splash: [], environment: [:], installed: { _ in false }
        )
        #expect(offline.first?.backend == .anthropic)
        #expect(offline.first { $0.backend == .splashLocal }?.endpointURL == MiniBoxSplashTier.fast.endpointURL)
        #expect(offline.contains { $0.backend == .ollama })
    }

    @Test func instantCommandsOnlyMatchEntireInstructions() {
        func action(_ input: String) -> SnapshotStudioAction? { Director.parseInstantLocalCommand(input)?.actions.first }
        for (input, backdrop) in [("fundo obsidian", "obsidian"), ("card social", "obsidian"), (" CARD ESTÚDIO ", "obsidian"),
                                  ("fundo aurora", "aurora"), ("fundo ocean", "ocean"), ("fundo sunset", "sunset"), ("sem fundo", "none")] {
            #expect(action(input) == .setStudioFrame(backdrop: backdrop, title: nil, caption: nil, aspectRatio: nil, windowChrome: nil))
        }
        for ratio in ["16:9", "1:1", "4:3"] {
            #expect(action(ratio) == .setStudioFrame(backdrop: "", title: nil, caption: nil, aspectRatio: ratio, windowChrome: nil))
        }
        #expect(action("quadrado") == action("1:1"))
        #expect(action("preto e branco") == .adjustImage(brightness: nil, contrast: nil, saturation: nil, sharpen: nil, grayscale: true, invert: nil))
        #expect(action("grayscale") == action("preto e branco"))
        #expect(action("mais nítido") == .adjustImage(brightness: nil, contrast: 1.25, saturation: nil, sharpen: 0.7, grayscale: nil, invert: nil))
        #expect(action("alto contraste") == action("mais nítido"))
        #expect(action("limpar desenhos") == .clearAnnotations)
        #expect(action("limpar tudo") == .resetStudio)
        #expect(action("desfazer") == .undoLast)
        #expect(action("copiar") == .export(target: "copy"))
        #expect(Director.parseInstantLocalCommand("copiar e desfazer") == nil)
        #expect(Director.parseInstantLocalCommand("destaque o botão com fundo aurora") == nil)
    }

    @Test func fencedBatchAndLogicalCanvasMapping() throws {
        let plan = Director.parseResponseJSON("""
        Aqui está {exemplo}:
        ```json
        {"reply":"Pronto }","actions":[
          {"type":"addAnnotation","kind":"rectangle","elementIndex":1,"filled":true,"color":"green"},
          {"type":"addAnnotation","kind":"arrow","from":[0.25,0.5],"to":{"x":1,"y":0}},
          {"type":"addAnnotation","kind":"step","normalizedRect":{"x":0.25,"y":0.5,"width":0.5,"height":0.25}},
          {"type":"setSpotlight","elementIndices":[1],"normalizedRects":[[0,0,0.5,1]],"dimOpacity":0.8},
          {"type":"cropTo","elementIndices":[1]},
          {"type":"relocate","elementIndex":1,"dx":-0.1,"dy":0.3},
          {"type":"export","target":"invalid"},
          {"type":"undoLast"}]}
        ```
        """)
        #expect(plan.replyPTBR == "Pronto }")
        let selection = CGRect(x: 120, y: 80, width: 400, height: 200)
        let textRect = CGRect(x: 220, y: 100, width: 100, height: 20)
        let elements = [VisionUIElement(rect: .zero, kind: .rectangle),
                        VisionUIElement(rect: textRect, kind: .textLine, text: "Salvar")]
        let prompt = Director.userPrompt("Marque", elements: elements, selectionRect: selection)
        #expect(prompt.contains(#"#1 textLine [0.2500,0.1000,0.2500,0.1000] "Salvar""#))
        #expect(Director.resolveElementRect(index: -1, elements: elements, selectionRect: selection) == nil)
        let annotations = plan.actions.compactMap {
            Director.annotation(from: $0, elements: elements, selectionRect: selection, defaultColor: .blue,
                                defaultStrokeWidth: 3, nextStepNumber: 4)
        }
        try #require(annotations.count == 3)
        #expect(annotations[0].kind == .rectangle(rect: textRect, filled: true))
        #expect(annotations[0].color == .green)
        #expect(annotations[1].kind == .arrow(start: CGPoint(x: 220, y: 180), end: CGPoint(x: 520, y: 80)))
        #expect(annotations[2].kind == .stepBadge(center: CGPoint(x: 320, y: 205), number: 4, radius: 13))
        #expect(Array(plan.actions.dropFirst(3)) == [
            .setSpotlight(elementIndices: [1], normalizedRects: [CGRect(x: 0, y: 0, width: 0.5, height: 1)], dimOpacity: 0.8),
            .cropTo(elementIndices: [1], normalizedRect: nil),
            .relocate(elementIndex: 1, normalizedRect: nil, dx: -0.1, dy: 0.3, label: nil), .undoLast
        ])
    }

    @Test func conversationAndArtifacts() {
        let reply = "O botão fica no canto."
        #expect(Director.parseResponseJSON(reply) == SnapshotStudioPlan(replyPTBR: reply, actions: []))
        let markdown = "Veja:\n```mermaid\ngraph TD; A-->B\n```\n```html\n<div>{}</div>\n```"
        #expect(Director.parseResponseJSON(markdown) == SnapshotStudioPlan(replyPTBR: markdown, actions: [
            .createArtifact(kind: "mermaid", title: "Diagrama", content: "graph TD; A-->B"),
            .createArtifact(kind: "html", title: "HTML", content: "<div>{}</div>")
        ]))
        let raw = #"{"reply":"Ok","actions":[{"type":"generateImage","prompt":"Aquarela"},{"type":"export","target":"save"}]}"#
        #expect(Director.parseResponseJSON(raw).actions == [.generateImage(prompt: "Aquarela"), .export(target: "save")])
    }

    private func body(_ request: URLRequest) throws -> JSON {
        let bytes = try #require(request.httpBody)
        return try #require(JSONSerialization.jsonObject(with: bytes) as? JSON)
    }

    @Test func visionPayloads() throws {
        let jpeg = Data([0xff, 0xd8, 0xff, 0xd9])
        let openAI = try Director.visionRequest(profile: .init(backend: .openAI, apiKey: "fixture"), prompt: "Veja", jpeg: jpeg)
        #expect(openAI.url?.path == "/v1/chat/completions")
        #expect(openAI.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        let messages = try #require(try body(openAI)["messages"] as? [JSON])
        #expect(messages.first?["role"] as? String == "system")
        let parts = try #require(messages.last?["content"] as? [JSON])
        #expect(parts.first?["type"] as? String == "image_url")
        #expect((parts.first?["image_url"] as? JSON)?["url"] as? String == "data:image/jpeg;base64,\(jpeg.base64EncodedString())")
        #expect(parts.last?["text"] as? String == "Veja")

        let claude = try Director.visionRequest(profile: .init(backend: .anthropic, apiKey: "fixture"), prompt: "Veja", jpeg: jpeg)
        #expect(claude.url?.path == "/v1/messages")
        #expect(claude.value(forHTTPHeaderField: "x-api-key") == "fixture")
        let payload = try body(claude)
        #expect(payload["system"] is String)
        let user = try #require((payload["messages"] as? [JSON])?.first)
        let image = try #require((user["content"] as? [JSON])?.first)
        #expect(image["type"] as? String == "image")
        #expect(image["source"] as? [String: String] == ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()])
    }

    @Test func boundedScreenshotAndEditRequests() throws {
        let context = try #require(CGContext(data: nil, width: 1600, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let jpeg = try Director.screenshotJPEG(#require(context.makeImage()))
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(decoded.width == 1400 && decoded.height == 700)
        let gemini = try Generator.imageRequest(screenshotJPEG: jpeg, prompt: "Pinte", backend: .gemini, apiKey: "fixture")
        #expect(gemini.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-image:generateContent")
        #expect(gemini.value(forHTTPHeaderField: "x-goog-api-key") == "fixture")
        let payload = try body(gemini)
        let config = try #require(payload["generationConfig"] as? JSON)
        #expect(config["responseModalities"] as? [String] == ["IMAGE", "TEXT"])
        let parts = try #require((payload["contents"] as? [JSON])?.first?["parts"] as? [JSON])
        #expect(parts.first?["text"] as? String == "Pinte")
        let inline = try #require(parts.last?["inlineData"] as? [String: String])
        #expect(inline["mimeType"] == "image/jpeg")
        #expect(inline["data"] == jpeg.base64EncodedString())

        let edit = try Generator.imageRequest(screenshotJPEG: jpeg, prompt: "Pinte", backend: .openAI, apiKey: "fixture")
        #expect(edit.url?.absoluteString == "https://api.openai.com/v1/images/edits")
        #expect(edit.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        let multipart = try #require(edit.httpBody)
        #expect(multipart.range(of: Data("name=\"model\"\r\n\r\ngpt-image-1.5\r\n".utf8)) != nil)
        #expect(multipart.range(of: Data("name=\"prompt\"\r\n\r\nPinte".utf8)) != nil)
        #expect(multipart.range(of: Data("Content-Type: image/png\r\n\r\n".utf8) + Data([137, 80, 78, 71])) != nil)
    }

    private final class StudioServer: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let url = request.url!
            let chat = url.path.hasSuffix("/chat/completions")
            let response = HTTPURLResponse(url: url, statusCode: chat ? 200 : 429, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if chat {
                let json = #"{"choices":[{"message":{"content":"{\"actions\":[{\"type\":\"generateImage\",\"prompt\":\"Edit\"}]}"}}]}"#
                client?.urlProtocol(self, didLoad: Data(json.utf8))
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    @Test func modelCannotAuthorizeImageEditsAndHTTPFailuresSurvive() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StudioServer.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let ctx = try #require(CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let screen = try #require(ctx.makeImage())
        func plan(_ prompt: String) async throws -> SnapshotStudioPlan {
            try await Director.plan(input: prompt, screenshot: screen, elements: [], selectionRect: CGRect(x: 0, y: 0, width: 24, height: 24),
                                    profile: .init(backend: .openAI, apiKey: "fixture"), allowImageGeneration: true, session: session)
        }
        let unsolicited = try await plan("Qual é o título?")
        #expect(unsolicited.actions.isEmpty && unsolicited.generatedImageData == nil)
        await #expect(throws: SnapshotStudioDirectorError.rejected(429)) { try await plan("Edite a imagem") }
    }

    @Test func generatorNeverResolvesAnotherProvider() async {
        await #expect(throws: SnapshotStudioDirectorError.missingImageGenKey) {
            try await Generator.generateOrEdit(screenshotJPEG: Data(), prompt: "Edit", preferredBackend: .splashLocal, apiKey: "fixture")
        }
        await #expect(throws: SnapshotStudioDirectorError.missingImageGenKey) {
            try await Generator.generateOrEdit(screenshotJPEG: Data(), prompt: "Edit", preferredBackend: .openAI, apiKey: "")
        }
    }

    @Test func imageResponseDecoders() throws {
        let bytes = Data([0, 1, 2, 3])
        let gemini = #"{"candidates":[{"content":{"parts":[{"text":"Pronto"},{"inlineData":{"data":"AAECAw=="}}]}}]}"#
        let openAI = #"{"data":[{"b64_json":"AAECAw=="}]}"#
        #expect(try Generator.decodeImage(Data(gemini.utf8), backend: .gemini) == bytes)
        #expect(try Generator.decodeImage(Data(openAI.utf8), backend: .openAI) == bytes)
        #expect(throws: SnapshotStudioDirectorError.invalidResponse) {
            try Generator.decodeImage(Data(#"{"candidates":[]}"#.utf8), backend: .gemini)
        }
    }
}
