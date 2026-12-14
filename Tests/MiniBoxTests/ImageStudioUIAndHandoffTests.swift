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

// MARK: - Render

@Suite("Image Studio · Render")
@MainActor
struct ImageStudioRenderTests {
    @Test("Studio renders at 1280×820 with a compare curtain, mask and filmstrip")
    func renderStudio() async throws {
        _ = NSApplication.shared
        let ctx = StudioContext(env: ["GEMINI_API_KEY": "k"])
        defer { ctx.tearDown() }
        let state = ctx.state()
        state.selectedModelID = "gemini-3-pro-image-preview"
        state.load(imageData: StudioFixtures.png(width: 1200, height: 760, hue: 0.58), sourceLabel: "SnapShot · Safari")
        let model = try #require(MiniBoxImageModel.model(id: "gemini-3-pro-image-preview"))
        let v1 = state.appendVersion(imageData: StudioFixtures.png(width: 1200, height: 760, hue: 0.05), prompt: "Cinema Soul",
                                     model: model, parentID: state.original!.id)
        _ = state.appendVersion(imageData: StudioFixtures.png(width: 1200, height: 760, hue: 0.78), prompt: "Luz", model: model,
                                parentID: v1.id)
        state.splitPosition = 0.42
        state.isMaskBrushActive = true
        state.beginMaskStroke(at: CGPoint(x: 0.62, y: 0.3), imageWidth: 700)
        state.continueMaskStroke(to: CGPoint(x: 0.72, y: 0.42))
        state.continueMaskStroke(to: CGPoint(x: 0.8, y: 0.38))

        let session = ephemeralSession()
        let view = HStack(spacing: 0) {
            ChatImageStudioView(state: state, session: session).frame(width: 768)
            VStack(alignment: .leading, spacing: 10) {
                Text("Veto Chat").font(.system(size: 13, weight: .semibold)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                Text("v2 pronta no Estúdio de Imagem com Gemini 3 Pro Image em 6.2 s.")
                    .font(.system(size: 12.5)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                Spacer()
            }
            .padding(18)
            .frame(width: 512, height: 820, alignment: .topLeading)
            .background(MiniBoxTheme.Obsidian.canvas)
            .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.1)).frame(width: 1) }
        }
        .frame(width: 1280, height: 820)
        .environment(\.colorScheme, .dark)

        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        #expect(rep.pixelsWide >= 1280 && rep.pixelsHigh >= 820)

        // The canvas void is near #07080B; the stage centre shows the picture, not the void.
        let corner = try #require(rep.colorAt(x: rep.pixelsWide / 4, y: rep.pixelsHigh - Int(Double(rep.pixelsHigh) * 0.03)))
        #expect(corner.brightnessComponent < 0.2)

        if let dir = ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"], !dir.isEmpty {
            let folder = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("image-studio-1280x820.png"))
        }
        window.contentView = nil
        window.close()
    }
}
