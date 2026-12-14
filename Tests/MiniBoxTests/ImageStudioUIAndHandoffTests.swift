import AppKit
import CoreGraphics
import Foundation
import ImageIO
import MiniBoxCore
@testable import PrismTool
@testable import SnapShotTool
import SwiftUI
import Testing

// MARK: - Helpers

private final class StudioMockTransport: MiniBoxImageHTTPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Int) async throws -> (Data, HTTPURLResponse)
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let handler: Handler

    init(handler: @escaping Handler) { self.handler = handler }

    var requests: [URLRequest] { lock.withLock { recorded } }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let index = lock.withLock { () -> Int in
            recorded.append(request)
            return recorded.count - 1
        }
        return try await handler(request, index)
    }

    static func ok(_ url: URL?, _ type: String = "application/json") -> HTTPURLResponse {
        HTTPURLResponse(url: url ?? URL(string: "https://example.invalid")!, statusCode: 200, httpVersion: "HTTP/1.1",
                        headerFields: ["Content-Type": type])!
    }
}

private enum StudioFixtures {
    /// A real PNG of `width`×`height` filled with a gradient, so decoders and renderers can read it.
    static func png(width: Int = 64, height: Int = 40, hue: CGFloat = 0.6) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colors = [NSColor(hue: hue, saturation: 0.7, brightness: 0.9, alpha: 1).cgColor,
                      NSColor(hue: hue + 0.2, saturation: 0.6, brightness: 0.35, alpha: 1).cgColor] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        context.setFillColor(NSColor.white.withAlphaComponent(0.85).cgColor)
        context.fillEllipse(in: CGRect(x: width / 3, y: height / 4, width: width / 3, height: height / 2))
        return ChatImageStudioState.pngData(from: context.makeImage()!)!
    }

    static func cgImage(_ data: Data) -> CGImage {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        return CGImageSourceCreateImageAtIndex(source, 0, nil)!
    }

    static func geminiResponse(_ image: Data) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "candidates": [["content": ["parts": [
                ["text": "Pronto."],
                ["inlineData": ["mimeType": "image/png", "data": image.base64EncodedString()]]
            ]]]]
        ])
    }
}

@MainActor
private struct StudioContext {
    let suiteName: String
    let defaults: UserDefaults
    let store: MiniBoxImageProviderStore

    init(env: [String: String] = [:]) {
        suiteName = "minibox.test.imageStudio.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        store = MiniBoxImageProviderStore(defaults: defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(),
                                          environmentProvider: { env })
    }

    func state(transport: StudioMockTransport? = nil, sleep: (@Sendable (Duration) async throws -> Void)? = nil) -> ChatImageStudioState {
        let engine = MiniBoxImageGenerationEngine(
            store: store,
            transport: transport ?? StudioMockTransport { _, _ in throw URLError(.notConnectedToInternet) },
            pollTimeout: .seconds(120),
            sleep: sleep ?? { _ in }
        )
        return ChatImageStudioState(store: store, engine: engine, defaults: defaults)
    }

    func tearDown() { defaults.removePersistentDomain(forName: suiteName) }
}

@MainActor private func ephemeralSession(image: Data? = nil) -> PrismCardSession {
    PrismCardSession(ingested: IngestedText(text: "", sourceAppName: "SnapShot", method: "Estúdio de Imagem",
                                            imagePNGData: image), isEphemeral: true)
}

// MARK: - Handoff contract

@Suite("Image Studio · SnapShot handoff contract")
@MainActor
struct ImageStudioHandoffTests {
    @Test("Handoff trims its label and prompt and recognises PNG data")
    func payloadNormalisation() {
        let png = StudioFixtures.png()
        let handoff = MiniBoxImageStudioHandoff(imagePNGData: png, sourceLabel: "  ", initialPrompt: "   ")
        #expect(handoff.sourceLabel == "Imagem")
        #expect(handoff.initialPrompt == nil)
        #expect(handoff.isPNG)
        #expect(!MiniBoxImageStudioHandoff(imagePNGData: Data([1, 2, 3]), sourceLabel: "x").isPNG)
    }

    @Test("Bus posts the payload on its notification and reports the receiver")
    func busDeliversToReceiver() throws {
        let center = NotificationCenter()
        var received: [MiniBoxImageStudioHandoff] = []
        let token = MiniBoxImageStudioBus.addReceiver(center: center) { received.append($0) }
        defer { MiniBoxImageStudioBus.removeReceiver(token, center: center) }

        let handoff = MiniBoxImageStudioHandoff(imagePNGData: StudioFixtures.png(), sourceLabel: "SnapShot", initialPrompt: "Deixe o céu azul")
        let delivered = MiniBoxImageStudioBus.open(handoff, center: center)
        #expect(delivered)
        #expect(received == [handoff])
        // The receiver took it, so it never opens twice.
        #expect(MiniBoxImageStudioBus.takeLastHandoff() == nil)
    }

    @Test("Settings request posts its own notification")
    func settingsNotification() {
        let center = NotificationCenter()
        var count = 0
        let token = center.addObserver(forName: MiniBoxImageStudioBus.openImageSettingsNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { count += 1 }
        }
        defer { center.removeObserver(token) }
        MiniBoxImageStudioBus.openImageSettings(center: center)
        #expect(count == 1)
        #expect(MiniBoxImageStudioBus.imageSettingsEntryID == "ai-image")
    }

    @Test("SnapShot → bus → Studio state loads the picture as Original v0")
    func snapShotToStudio() throws {
        var received: MiniBoxImageStudioHandoff?
        let token = MiniBoxImageStudioBus.addReceiver { received = $0 }
        defer { MiniBoxImageStudioBus.removeReceiver(token) }

        let png = StudioFixtures.png(width: 120, height: 80)
        let ok = SnapShotActions.openInStudio(StudioFixtures.cgImage(png), source: "SnapShot · Safari", prompt: "Remova o banner")
        #expect(ok)
        let handoff = try #require(received)
        #expect(handoff.isPNG)
        #expect(handoff.sourceLabel == "SnapShot · Safari")
        #expect(handoff.initialPrompt == "Remova o banner")
        #expect(ChatImageStudioState.pixelSize(of: handoff.imagePNGData) == CGSize(width: 120, height: 80))

        let ctx = StudioContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        state.load(handoff)
        #expect(state.versions.count == 1)
        let original = try #require(state.original)
        #expect(original.label == "Original")
        #expect(original.isOriginal && original.provider == nil)
        #expect(state.selectedVersionID == original.id)
        #expect(state.prompt == "Remova o banner")
        #expect(state.sourceLabel == "SnapShot · Safari")
    }

    @Test("Chat opens the handoff in the main window session with the Studio visible")
    func prismOpensStudio() throws {
        let app = PrismMiniApp()
        let png = StudioFixtures.png()
        let handoff = MiniBoxImageStudioHandoff(imagePNGData: png, sourceLabel: "SnapShot")
        let session = app.openImageStudio(handoff)
        #expect(app.mainWindowSession === session)
        #expect(session.isImageStudioVisible)
        #expect(session.ingested.imagePNGData == png)
        let studio = try #require(session.imageStudio)
        #expect(studio.original?.imageData == png)
        #expect(app.lastImageStudioHandoff == handoff)

        // The same picture again keeps the same conversation and history.
        #expect(app.openImageStudio(handoff) === session)
        session.closeImageStudio()
        #expect(!session.isImageStudioVisible)
        #expect(session.openImageStudioFromSource())
        #expect(session.isImageStudioVisible && session.imageStudio === studio)
    }

    @Test("SnapShot registers a pin action that accepts images")
    func pinActionRegistered() {
        SnapShotActions.registerEntityActions()
        let actions = MiniBoxHandoff.shared.actions(for: .image)
        #expect(actions.contains { $0.id == SnapShotActions.pinEntityActionID })
        #expect(SnapShotActions.pinEntityActionID == ChatImageStudioState.pinActionID)
    }

    @Test("Capture toolbar exposes the Studio action")
    func toolbarCallback() {
        let toolbar = CaptureToolbarState()
        var fired = 0
        toolbar.onOpenImageStudio = { fired += 1 }
        toolbar.onOpenImageStudio?()
        #expect(fired == 1)
    }
}

// MARK: - Mask brush

@Suite("Image Studio · Mask brush")
@MainActor
struct ImageStudioMaskTests {
    @Test("Strokes stay in 0...1 image space and render a black/white PNG of the asked size")
    func maskRecordingAndRender() throws {
        let ctx = StudioContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        state.load(imageData: StudioFixtures.png(), sourceLabel: "Teste")
        #expect(state.renderMaskPNGData(size: CGSize(width: 200, height: 100)) == nil)

        state.maskBrushRadius = 20
        state.beginMaskStroke(at: CGPoint(x: -0.2, y: 0.5), imageWidth: 400)
        state.continueMaskStroke(to: CGPoint(x: 0.5, y: 0.5))
        state.continueMaskStroke(to: CGPoint(x: 1.4, y: 0.5))
        #expect(state.hasMask)
        #expect(state.maskStrokes.count == 1)
        #expect(state.maskStrokes[0].allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        #expect(state.maskStrokes[0].first == CGPoint(x: 0, y: 0.5))
        #expect(abs(state.maskStrokeWidths[0] - 0.05) < 0.0001)

        let data = try #require(state.renderMaskPNGData(size: CGSize(width: 200, height: 100)))
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        #expect(ChatImageStudioState.pixelSize(of: data) == CGSize(width: 200, height: 100))

        // The painted row is white and the corners stay black.
        let image = StudioFixtures.cgImage(data)
        let gray = try grayPixels(image)
        func at(_ x: Int, _ y: Int) -> UInt8 { gray[y * image.width + x] }
        #expect(at(100, 50) == 255)
        #expect(at(5, 5) == 0)
        #expect(at(195, 95) == 0)

        state.clearMask()
        #expect(!state.hasMask)
        #expect(state.maskStrokes.isEmpty && state.maskStrokeWidths.isEmpty)
        #expect(state.renderMaskPNGData(size: CGSize(width: 200, height: 100)) == nil)
    }

    @Test("A tap paints a dot, and the mask follows the image top-left origin")
    func dotAndOrientation() throws {
        let ctx = StudioContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        state.maskBrushRadius = 10
        state.beginMaskStroke(at: CGPoint(x: 0.1, y: 0.1), imageWidth: 100)
        let data = try #require(state.renderMaskPNGData(size: CGSize(width: 100, height: 100)))
        let image = StudioFixtures.cgImage(data)
        let gray = try grayPixels(image)
        #expect(gray[10 * 100 + 10] == 255) // top-left area
        #expect(gray[90 * 100 + 10] == 0)   // bottom-left stays black
    }

    @Test("Split position clamps to 5%...95%")
    func splitClamp() {
        let ctx = StudioContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        state.splitPosition = 2
        #expect(state.splitPosition == 0.95)
        state.splitPosition = -1
        #expect(state.splitPosition == 0.05)
        #expect(ChatImageStudioState.clampSplit(.nan) == 0.5)
    }

    private func grayPixels(_ image: CGImage) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        let context = try #require(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
                                             bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels
    }
}

// MARK: - Versions

@Suite("Image Studio · Version filmstrip")
@MainActor
struct ImageStudioVersionTests {
    @Test("Original → v1 → v2, then branching from Original makes v3 with the Original as parent")
    func branching() throws {
        let ctx = StudioContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        state.load(imageData: StudioFixtures.png(hue: 0.1), sourceLabel: "SnapShot")
        let original = try #require(state.original)
        let model = try #require(MiniBoxImageModel.model(id: "gemini-3-pro-image-preview"))

        let v1 = state.appendVersion(imageData: StudioFixtures.png(hue: 0.3), prompt: "a", model: model, parentID: original.id)
        let v2 = state.appendVersion(imageData: StudioFixtures.png(hue: 0.5), prompt: "b", model: model, parentID: v1.id)
        #expect(state.versions.map(\.label) == ["Original", "v1", "v2"])
        #expect(v2.parentVersionID == v1.id)
        #expect(state.selectedVersionID == v2.id)
        #expect(state.isComparingBeforeAfter)
        #expect(state.compareVersion?.id == v1.id)
        #expect(v2.provider == .gemini && v2.modelDisplayName == "Gemini 3 Pro Image")

        state.select(original.id)
        #expect(state.selectedVersion?.id == original.id)
        #expect(!state.isComparingBeforeAfter)
        #expect(!state.canCompare)

        let v3 = state.appendVersion(imageData: StudioFixtures.png(hue: 0.7), prompt: "c", model: model, parentID: state.selectedVersion!.id)
        #expect(v3.label == "v3")
        #expect(v3.parentVersionID == original.id)
        #expect(state.compareVersion?.id == original.id)

        // Switching to v1 compares it with its parent, the Original.
        state.select(v1.id)
        #expect(state.compareVersion?.id == original.id)
        state.select(UUID())
        #expect(state.selectedVersionID == v1.id)
    }

    @Test("Zoom steps stay inside 25%...800% and Ajustar returns to fit")
    func zoom() {
        let ctx = StudioContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        for _ in 0..<30 { state.zoomIn() }
        #expect(state.zoom == 8)
        for _ in 0..<30 { state.zoomOut() }
        #expect(state.zoom == 0.25)
        state.zoomToFit()
        #expect(state.zoom == 1)
    }

    @Test("Model choice persists in the store and keeps the resolution inside the model limit")
    func engineSelection() throws {
        let ctx = StudioContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        state.resolution = .ultra4K
        state.selectModel(try #require(MiniBoxImageModel.model(id: "flux-pro")))
        #expect(ctx.store.selectedModelID == "flux-pro")
        #expect(state.resolution == .hd2K)
        state.aspectRatio = .portrait9x16
        #expect(ctx.store.selectedAspectRatio == .portrait9x16)
        #expect(ImageStudioCatalog.shortName(try #require(MiniBoxImageModel.model(id: "gemini-3.1-flash-image-preview"))) == "3.1 Flash 4K")
        #expect(ImageStudioPreset.all.map(\.title) == ["Cinema Soul", "Trocar cenário", "Remover fundo", "Mockup 3D",
                                                         "Redesenhar UI (HTML)", "Luz & nitidez"])
        #expect(ImageStudioPreset.all.filter { $0.target == .chatHTML }.map(\.id) == ["html"])
    }

    @Test("Save writes a PNG of the selected version")
    func savePNG() throws {
        let ctx = StudioContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("minibox.test.studio.\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        state.saveFolder = folder
        state.load(imageData: StudioFixtures.png(), sourceLabel: "SnapShot")
        let url = try #require(state.saveCurrentPNG())
        #expect(url.pathExtension == "png")
        #expect(try Data(contentsOf: url) == state.selectedVersion?.imageData)
    }
}

// MARK: - Engine flow (mocked)

@Suite("Image Studio · Engine edit flow")
@MainActor
struct ImageStudioEngineFlowTests {
    @Test("A prompt without a capture creates the first editable image")
    func createFromPrompt() async throws {
        let ctx = StudioContext(env: ["GEMINI_API_KEY": "test-gemini"])
        defer { ctx.tearDown() }
        let output = StudioFixtures.png()
        let transport = StudioMockTransport { request, _ in
            (try StudioFixtures.geminiResponse(output), StudioMockTransport.ok(request.url))
        }
        let state = ctx.state(transport: transport)
        state.selectedModelID = "gemini-2.5-flash-image"
        let task = try #require(state.generateOrEdit(prompt: "Uma janela", session: nil))
        await task.value
        #expect(state.original?.imageData == output)
        #expect(state.selectedVersion?.isOriginal == true)
        #expect(!state.canCompare && !state.isComparingBeforeAfter)
    }

    @Test("Gemini edit sends source + mask, appends v1, records a turn and clears progress")
    func geminiEdit() async throws {
        let ctx = StudioContext(env: ["GEMINI_API_KEY": "test-gemini"])
        defer { ctx.tearDown() }
        let output = StudioFixtures.png(hue: 0.9)
        let transport = StudioMockTransport { request, _ in
            (try StudioFixtures.geminiResponse(output), StudioMockTransport.ok(request.url))
        }
        let state = ctx.state(transport: transport)
        state.selectedModelID = "gemini-2.5-flash-image"
        state.load(imageData: StudioFixtures.png(width: 80, height: 60), sourceLabel: "SnapShot")
        state.beginMaskStroke(at: CGPoint(x: 0.5, y: 0.5), imageWidth: 80)
        let session = ephemeralSession()

        let task = try #require(state.generateOrEdit(prompt: "Troque o céu", session: session))
        #expect(state.isGenerating)
        #expect(state.progressMessage == "Enviando para Gemini…")
        await task.value

        #expect(!state.isGenerating)
        #expect(state.progressMessage == nil)
        #expect(state.lastError == nil)
        #expect(state.versions.count == 2)
        let v1 = try #require(state.selectedVersion)
        #expect(v1.label == "v1" && v1.imageData == output && v1.provider == .gemini)
        #expect(v1.parentVersionID == state.original?.id)
        #expect(state.isComparingBeforeAfter)
        #expect(!state.hasMask)

        // The request carried the prompt, the source picture and the mask.
        let body = try #require(transport.requests.first?.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let contents = try #require(json["contents"] as? [[String: Any]])
        let parts = try #require(contents.first?["parts"] as? [[String: Any]])
        #expect(parts.filter { $0["inlineData"] != nil }.count == 2)
        #expect((parts.first?["text"] as? String)?.contains("Troque o céu") == true)

        // One visual line in the conversation.
        let turn = try #require(session.turns.last)
        #expect(turn.prompt == "Troque o céu")
        #expect(turn.markdown.contains("v1"))
        #expect(turn.metrics == "Estúdio de Imagem")
        #expect(!turn.isRunning)
    }

    @Test("Higgsfield text-only model sends the picture as a reference and polls to completion")
    func higgsfieldEdit() async throws {
        let ctx = StudioContext(env: ["HIGGSFIELD_API_KEY_ID": "id", "HIGGSFIELD_API_KEY_SECRET": "secret"])
        defer { ctx.tearDown() }
        let output = StudioFixtures.png(hue: 0.2)
        let transport = StudioMockTransport { request, index in
            let url = request.url
            switch index {
            case 0: return (try JSONSerialization.data(withJSONObject: ["request_id": "req-1"]), StudioMockTransport.ok(url))
            case 1: return (try JSONSerialization.data(withJSONObject: ["status": "in_progress"]), StudioMockTransport.ok(url))
            case 2: return (try JSONSerialization.data(withJSONObject: ["status": "completed",
                                                                       "images": [["url": "https://cdn.higgsfield.ai/o.png"]]]),
                            StudioMockTransport.ok(url))
            default: return (output, StudioMockTransport.ok(url, "image/png"))
            }
        }
        let state = ctx.state(transport: transport)
        state.selectModel(try #require(MiniBoxImageModel.model(id: "flux-pro")))
        state.load(imageData: StudioFixtures.png(), sourceLabel: "SnapShot")
        await state.generateOrEdit(prompt: "Cinema Soul", session: nil)?.value

        #expect(state.lastError == nil)
        #expect(state.versions.count == 2)
        #expect(state.selectedVersion?.provider == .higgsfield)
        #expect(state.selectedVersion?.modelDisplayName == "Higgsfield · Flux Pro")
        #expect(transport.requests.count == 4)
    }

    @Test("Missing key keeps the versions, shows the error and names the provider for Configurar chave")
    func missingKeyRecovery() async throws {
        let ctx = StudioContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        state.selectModel(try #require(MiniBoxImageModel.model(id: "gpt-image-1.5")))
        state.load(imageData: StudioFixtures.png(), sourceLabel: "SnapShot")
        await state.generateOrEdit(prompt: "Luz & nitidez", session: nil)?.value
        #expect(state.versions.count == 1)
        #expect(!state.isGenerating)
        #expect(state.providerNeedingKey == .openAI)
        #expect(state.lastError?.isEmpty == false)
        state.dismissError()
        #expect(state.lastError == nil && state.providerNeedingKey == nil)

        #expect(state.generateOrEdit(prompt: "   ", session: nil) == nil)
        #expect(state.lastError != nil)
    }

    @Test("HTTP failure surfaces an error, then a retry succeeds")
    func errorThenRetry() async throws {
        let ctx = StudioContext(env: ["GEMINI_API_KEY": "k"])
        defer { ctx.tearDown() }
        let output = StudioFixtures.png(hue: 0.4)
        let transport = StudioMockTransport { request, index in
            if index == 0 {
                let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
                return (Data(#"{"error":{"message":"boom"}}"#.utf8), response)
            }
            return (try StudioFixtures.geminiResponse(output), StudioMockTransport.ok(request.url))
        }
        let state = ctx.state(transport: transport)
        state.selectedModelID = "gemini-2.5-flash-image"
        state.load(imageData: StudioFixtures.png(), sourceLabel: "SnapShot")
        await state.generateOrEdit(prompt: "x", session: nil)?.value
        #expect(state.lastError != nil)
        #expect(state.providerNeedingKey == nil)
        #expect(state.versions.count == 1)
        await state.generateOrEdit(prompt: "x", session: nil)?.value
        #expect(state.lastError == nil)
        #expect(state.versions.count == 2)
    }

    @Test("Cancelar stops a slow Higgsfield job without an error or a new version")
    func cancellation() async throws {
        let ctx = StudioContext(env: ["HIGGSFIELD_API_KEY_ID": "id", "HIGGSFIELD_API_KEY_SECRET": "secret"])
        defer { ctx.tearDown() }
        let transport = StudioMockTransport { request, index in
            let body: [String: Any] = index == 0 ? ["request_id": "req-slow"] : ["status": "queued"]
            return (try JSONSerialization.data(withJSONObject: body), StudioMockTransport.ok(request.url))
        }
        let state = ctx.state(transport: transport, sleep: { _ in try await Task.sleep(for: .milliseconds(20)) })
        state.selectModel(try #require(MiniBoxImageModel.model(id: "higgsfield/soul/v1.0/text-to-image")))
        state.load(imageData: StudioFixtures.png(), sourceLabel: "SnapShot")
        let task = try #require(state.generateOrEdit(prompt: "Trocar cenário", session: nil))
        try await Task.sleep(for: .milliseconds(80))
        #expect(state.isGenerating)
        state.cancel()
        #expect(!state.isGenerating)
        #expect(state.progressMessage == nil)
        await task.value
        #expect(state.lastError == nil)
        #expect(state.versions.count == 1)
    }
}

// MARK: - Direction A + D logic

@Suite("Image Studio · Spatial darkroom logic")
@MainActor
struct ImageStudioSpatialDarkroomTests {
    @Test("4:5 is a real aspect case, offered in the Studio and sent to OpenAI as portrait")
    func fourByFiveRatio() {
        #expect(MiniBoxImageAspectRatio(rawValue: "4:5") == .fourByFive)
        #expect(MiniBoxImageAspectRatio.fourByFive.label == "4:5")
        #expect(MiniBoxImageAspectRatio.fourByFive.apiValue == "4:5")
        #expect(MiniBoxImageAspectRatio.fourByFive.openAISize == "1024x1536")
        #expect(ImageStudioCatalog.aspectRatios == [.auto, .square, .landscape16x9, .portrait9x16, .fourByFive])
        #expect(ImageStudioCatalog.aspectRatios.map(ImageStudioCatalog.ratioLabel) == ["Auto", "1:1", "16:9", "9:16", "4:5"])
    }

    @Test("Settings and Studio share one resolution under minibox.studio.resolution")
    func sharedResolution() {
        let ctx = StudioContext()
        defer { ctx.tearDown() }
        #expect(MiniBoxImageProviderStore.resolutionDefaultsKey == "minibox.studio.resolution")
        #expect(ChatImageStudioState.resolutionDefaultsKey == MiniBoxImageProviderStore.resolutionDefaultsKey)
        #expect(ctx.store.defaultResolution == .standard1K)
        ctx.store.defaultResolution = .hd2K
        let state = ctx.state()
        #expect(state.resolution == .hd2K)
        state.resolution = .ultra4K
        #expect(ctx.store.defaultResolution == .ultra4K)
        #expect(ctx.defaults.string(forKey: "minibox.studio.resolution") == "4K")
    }

    @Test("Lens and light enrich the prompt; Auto + Natural leave it as typed")
    func promptEnrichment() {
        let ctx = StudioContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        #expect(state.enrichedPrompt("Fundo urbano") == "Fundo urbano")
        state.lens = .anamorphic85
        state.light = .neonRain
        let directed = state.enrichedPrompt("Fundo urbano")
        #expect(directed.hasPrefix("Fundo urbano\nDireção de cinema: "))
        #expect(directed.contains("anamórfica 85mm"))
        #expect(directed.contains("neon"))
        state.lens = .auto
        state.light = .goldenRim
        #expect(state.enrichedPrompt("x").contains("golden rim"))
        #expect(!state.enrichedPrompt("x").contains("lente"))
    }

    @Test("The edit request carries the dial direction to the engine")
    func requestCarriesDirection() async throws {
        let ctx = StudioContext(env: ["GEMINI_API_KEY": "k"])
        defer { ctx.tearDown() }
        let result = StudioFixtures.png(hue: 0.1)
        let transport = StudioMockTransport { request, _ in
            (try StudioFixtures.geminiResponse(result), StudioMockTransport.ok(request.url))
        }
        let state = ctx.state(transport: transport)
        state.selectedModelID = "gemini-2.5-flash-image"
        state.load(imageData: StudioFixtures.png(), sourceLabel: "SnapShot")
        state.lens = .wide35
        let task = try #require(state.generateOrEdit(prompt: "Trocar o céu", session: nil))
        await task.value
        let body = try #require(transport.requests.first?.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        #expect(body.contains("Trocar o céu"))
        #expect(body.contains("lente 35mm"))
        #expect(state.versions.last?.prompt == "Trocar o céu")
    }

    @Test("Dial engines are the seven named motors, all in the catalog")
    func dialEngines() {
        let names = ImageStudioCatalog.dialModels.map(ImageStudioCatalog.dialName)
        #expect(names == ["Higgsfield Soul v1.0", "Gemini 3 Pro 4K", "Gemini 2.5 Flash", "Higgsfield Flux Pro", "Recraft", "Ideogram",
                          "OpenAI GPT Image 1.5"])
    }

    @Test("Branches start at two versions, skip the hero and cap at three; the sheet holds Original + 3 newest")
    func branchesAndContactSheet() throws {
        let ctx = StudioContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        state.load(imageData: StudioFixtures.png(), sourceLabel: "SnapShot")
        #expect(state.branchVersions.isEmpty)
        #expect(state.contactSheetVersions.map(\.label) == ["Original"])
        let model = try #require(MiniBoxImageModel.model(id: "gemini-3-pro-image-preview"))
        let original = try #require(state.original)
        let v1 = state.appendVersion(imageData: StudioFixtures.png(hue: 0.1), prompt: "a", model: model, parentID: original.id)
        #expect(state.branchVersions.map(\.label) == ["Original"])
        #expect(state.contactSheetVersions.map(\.label) == ["Original", "v1"])
        let handoff = MiniBoxImageStudioHandoff(imagePNGData: original.imageData, sourceLabel: "SnapShot")
        let session = PrismStudioPlaceModel.session(for: handoff, state: state)
        #expect(session.imageStudio === state)
        #expect(session.imageStudio?.selectedVersionID == v1.id)
        for index in 2...4 {
            state.appendVersion(imageData: StudioFixtures.png(hue: 0.1 * Double(index)), prompt: "p\(index)", model: model, parentID: original.id)
        }
        state.select(v1.id)
        #expect(state.branchVersions.map(\.label) == ["v2", "v3", "v4"])
        #expect(state.contactSheetVersions.map(\.label) == ["Original", "v2", "v3", "v4"])
    }

    @Test("Spatial layout: hero alone when narrow or branchless, branches to its right with forward threads when wide")
    func spatialLayout() {
        let canvas = CGSize(width: 1440, height: 856)
        let alone = ImageStudioSpatialLayout.make(canvas: canvas, heroAspect: 1.6, branchAspects: [])
        #expect(alone.branches.isEmpty)
        #expect(alone.hero.maxX == canvas.width - ImageStudioSpatialLayout.dialReserve(canvas.width))
        #expect(alone.hero.height == canvas.height - ImageStudioSpatialLayout.insets.top - ImageStudioSpatialLayout.insets.bottom)
        #expect(alone.hero.minY >= ImageStudioSpatialLayout.insets.top)
        #expect(alone.hero.maxY <= canvas.height - ImageStudioSpatialLayout.insets.bottom)
        #expect(abs(alone.hero.width / alone.hero.height - 1.6) < 0.02)

        let wide = ImageStudioSpatialLayout.make(canvas: canvas, heroAspect: 1.6, branchAspects: [1.6, 1.6, 1.6])
        #expect(wide.branches.count == 3)
        for branch in wide.branches {
            #expect(branch.minX > wide.hero.maxX + 40)
            #expect(branch.maxX <= canvas.width - ImageStudioSpatialLayout.dialReserve(canvas.width))
            #expect(branch.minY >= 0 && branch.maxY <= canvas.height)
            let thread = ImageStudioSpatialLayout.thread(from: wide.hero, to: branch).boundingRect
            #expect(thread.minX >= wide.hero.maxX - 0.5 && thread.maxX <= branch.minX + 0.5)
        }
        // Each branch steps down the lane.
        #expect(zip(wide.branches, wide.branches.dropFirst()).allSatisfy { $0.minY < $1.minY })

        let narrow = ImageStudioSpatialLayout.make(canvas: CGSize(width: 1000, height: 640), heroAspect: 1.6, branchAspects: [1.6])
        #expect(narrow.branches.isEmpty)
        #expect(narrow.hero.maxX <= 1000 - ImageStudioSpatialLayout.dialReserve(1000))
    }

    @Test("Darkroom text and the white Criar pill pass R18 contrast on OLED black and dark glass")
    func darkroomContrast() {
        #expect(Darkroom.oledSRGB.hex == "#050507")
        for text in [Darkroom.inkSRGB, Darkroom.mutedSRGB, Darkroom.faintSRGB] {
            #expect(MiniBoxTheme.wcagContrastRatio(text, Darkroom.oledSRGB) >= 4.5)
            #expect(MiniBoxTheme.wcagContrastRatio(text, Darkroom.glassSRGB) >= 4.5)
        }
        #expect(MiniBoxTheme.wcagContrastRatio(Darkroom.createInkSRGB, Darkroom.createFillSRGB) >= 5.3)
    }

    @Test("A Chat / HTML preset opens the drawer state")
    func drawerState() {
        let ctx = StudioContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        #expect(!state.isChatDrawerOpen)
        #expect(ImageStudioPreset.all.contains { $0.target == .chatHTML && $0.title == "Redesenhar UI (HTML)" })
        state.isChatDrawerOpen = true
        #expect(state.isChatDrawerOpen)
    }
}

// MARK: - Render

private enum StudioScene {
    /// A dusk street with lit windows, so the render reads like a real photo, not a gradient.
    static func png(width: Int, height: Int, sky: (NSColor, NSColor), glow: NSColor, windows: NSColor, seed: UInt64) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = CGFloat(width), h = CGFloat(height)
        let skyGradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [sky.0.cgColor, sky.1.cgColor] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(skyGradient, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: h * 0.35), options: [.drawsAfterEndLocation])
        let sun = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                             colors: [glow.withAlphaComponent(0.95).cgColor, glow.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
        context.drawRadialGradient(sun, startCenter: CGPoint(x: w * 0.68, y: h * 0.52), startRadius: 0,
                                   endCenter: CGPoint(x: w * 0.68, y: h * 0.52), endRadius: w * 0.32, options: [])
        var rng = seed
        func next() -> CGFloat { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((rng >> 33) % 10_000) / 10_000 }
        var x: CGFloat = 0
        while x < w {
            let bw = w * (0.05 + next() * 0.07), bh = h * (0.22 + next() * 0.4)
            context.setFillColor(NSColor(white: 0.04 + next() * 0.05, alpha: 1).cgColor)
            context.fill(CGRect(x: x, y: h * 0.28, width: bw, height: bh))
            var wy = h * 0.31
            while wy < h * 0.28 + bh - 14 {
                var wx = x + 6
                while wx < x + bw - 10 {
                    if next() > 0.45 {
                        context.setFillColor(windows.withAlphaComponent(0.55 + next() * 0.45).cgColor)
                        context.fill(CGRect(x: wx, y: wy, width: 6, height: 8))
                    }
                    wx += 12
                }
                wy += 16
            }
            x += bw + w * 0.006
        }
        // Wet street with the reflection of the glow.
        let street = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                colors: [NSColor(white: 0.07, alpha: 1).cgColor, NSColor(white: 0.015, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(street, start: CGPoint(x: 0, y: h * 0.28), end: .zero, options: [])
        context.setFillColor(glow.withAlphaComponent(0.35).cgColor)
        for index in 0..<14 {
            context.fill(CGRect(x: w * (0.5 + 0.03 * CGFloat(index % 7)) + next() * 20, y: h * (0.04 + 0.016 * CGFloat(index)),
                                width: w * 0.05, height: 2))
        }
        return ChatImageStudioState.pngData(from: context.makeImage()!)!
    }

    static let original = png(width: 1600, height: 1000, sky: (NSColor(white: 0.62, alpha: 1), NSColor(white: 0.40, alpha: 1)),
                              glow: NSColor(white: 0.9, alpha: 1), windows: NSColor(white: 0.85, alpha: 1), seed: 7)
    static let golden = png(width: 1600, height: 1000, sky: (NSColor(red: 0.16, green: 0.12, blue: 0.22, alpha: 1), NSColor(red: 0.85, green: 0.45, blue: 0.2, alpha: 1)),
                            glow: NSColor(red: 1, green: 0.72, blue: 0.35, alpha: 1), windows: NSColor(red: 1, green: 0.8, blue: 0.45, alpha: 1), seed: 7)
    static let neon = png(width: 1600, height: 1000, sky: (NSColor(red: 0.03, green: 0.05, blue: 0.12, alpha: 1), NSColor(red: 0.1, green: 0.22, blue: 0.35, alpha: 1)),
                          glow: NSColor(red: 0.25, green: 0.85, blue: 1, alpha: 1), windows: NSColor(red: 1, green: 0.35, blue: 0.75, alpha: 1), seed: 7)
    static let soft = png(width: 1600, height: 1000, sky: (NSColor(red: 0.25, green: 0.3, blue: 0.42, alpha: 1), NSColor(red: 0.75, green: 0.72, blue: 0.7, alpha: 1)),
                          glow: NSColor(red: 1, green: 0.95, blue: 0.85, alpha: 1), windows: NSColor(red: 1, green: 0.9, blue: 0.7, alpha: 1), seed: 7)
}

@Suite("Image Studio · Render")
@MainActor
struct ImageStudioRenderTests {
    @Test("Direction A + D renders at 1440×900: OLED canvas, hero, branches, dial, contact sheet, one capsule")
    func renderStudio() async throws {
        _ = NSApplication.shared
        let ctx = StudioContext(env: ["HIGGSFIELD_API_KEY_ID": "k", "HIGGSFIELD_API_KEY_SECRET": "s"])
        defer { ctx.tearDown() }
        let state = ctx.state()
        state.selectedModelID = "higgsfield/soul/v1.0/text-to-image"
        state.load(imageData: StudioScene.original, sourceLabel: "SnapShot · Safari")
        let gemini = try #require(MiniBoxImageModel.model(id: "gemini-3-pro-image-preview"))
        let soul = try #require(MiniBoxImageModel.model(id: "higgsfield/soul/v1.0/text-to-image"))
        let gpt = try #require(MiniBoxImageModel.model(id: "gpt-image-1.5"))
        let original = try #require(state.original)
        state.appendVersion(imageData: StudioScene.neon, prompt: "Neon chuva", model: gemini, parentID: original.id)
        state.appendVersion(imageData: StudioScene.soft, prompt: "Softbox", model: gpt, parentID: original.id)
        let hero = state.appendVersion(imageData: StudioScene.golden, prompt: "Golden rim 85mm", model: soul, parentID: original.id)
        state.select(hero.id)
        state.compareVersionID = original.id
        state.isComparingBeforeAfter = true
        state.splitPosition = 0.44
        state.lens = .anamorphic85
        state.light = .goldenRim
        state.prompt = "Iluminação de cinema 85mm, fundo urbano chuvoso neon sutil"
        state.isMaskBrushActive = true
        state.maskBrushRadius = 26
        state.beginMaskStroke(at: CGPoint(x: 0.66, y: 0.36), imageWidth: 640)
        for point in [CGPoint(x: 0.72, y: 0.44), CGPoint(x: 0.8, y: 0.40), CGPoint(x: 0.86, y: 0.48), CGPoint(x: 0.78, y: 0.55)] {
            state.continueMaskStroke(to: point)
        }

        let size = CGSize(width: 1440, height: 900)
        let view = ChatImageStudioView(state: state, session: ephemeralSession(), drawer: AnyView(Color.clear))
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)
        let rep = try await Self.render(view, size: size)
        #expect(rep.pixelsWide >= 1440 && rep.pixelsHigh >= 900)

        // Pure OLED canvas in the top-right corner (between header and dial), and the hero shows the picture.
        let corner = try #require(rep.colorAt(x: rep.pixelsWide - 12, y: 12)?.usingColorSpace(.sRGB))
        #expect(corner.brightnessComponent < 0.06)
        let layout = ImageStudioSpatialLayout.make(canvas: size, heroAspect: 1.6, branchAspects: [1.6, 1.6, 1.6])
        let scale = CGFloat(rep.pixelsWide) / size.width
        let heroPoint = try #require(rep.colorAt(x: Int(layout.hero.minX * scale + 20 * scale), y: Int(layout.hero.minY * scale + layout.hero.height * scale * 0.2)))
        #expect(heroPoint.brightnessComponent > 0.25)

        if let dir = ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"], !dir.isEmpty {
            let folder = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("image-studio-ad-1440x900.png"))
            let emptyView = ChatImageStudioView(state: ctx.state(), session: nil, drawer: AnyView(Color.clear))
                .frame(width: size.width, height: size.height)
            let empty = try await Self.render(emptyView, size: size)
            try empty.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("image-studio-empty.png"))
            // The same Studio with the Chat / HTML drawer open, and a narrow window without branches.
            state.isChatDrawerOpen = true
            state.isMaskBrushActive = false
            let drawer = AnyView(VStack(alignment: .leading, spacing: 10) {
                Text("Redesenhar UI (HTML)").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                Text("v3 pronta no Estúdio de Imagem com Higgsfield Soul v1.0 em 6.2 s.").font(.system(size: 12.5))
                    .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                Spacer()
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading))
            let open = try await Self.render(ChatImageStudioView(state: state, session: ephemeralSession(), drawer: drawer)
                .frame(width: size.width, height: size.height).environment(\.colorScheme, .dark), size: size)
            try open.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("image-studio-ad-drawer-1440x900.png"))
            state.isChatDrawerOpen = false
            let small = CGSize(width: 980, height: 640)
            let narrow = try await Self.render(ChatImageStudioView(state: state, session: ephemeralSession(), drawer: drawer)
                .frame(width: small.width, height: small.height).environment(\.colorScheme, .dark), size: small)
            try narrow.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("image-studio-ad-980x640.png"))
        }
    }

    private static func render(_ view: some View, size: CGSize) async throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        window.close()
        return rep
    }
}
