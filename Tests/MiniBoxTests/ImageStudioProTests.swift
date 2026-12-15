import AppKit
import CoreGraphics
import Foundation
import ImageIO
import MiniBoxCore
@testable import PrismTool
import Testing

// MARK: - Helpers

/// Runs image jobs without a provider: records each request and answers with a drawn picture.
private final class StubImageRunner: ImageStudioImageRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [MiniBoxImageEditRequest] = []
    let answer: Data

    init(answer: Data) { self.answer = answer }

    var requests: [MiniBoxImageEditRequest] { lock.withLock { recorded } }

    func run(_ request: MiniBoxImageEditRequest, profile: MiniBoxAIProfile?,
             onProgress: @escaping @Sendable (MiniBoxImageProgress) -> Void) async throws -> MiniBoxImageEditResult {
        lock.withLock { recorded.append(request) }
        return MiniBoxImageEditResult(imageData: answer, mimeType: "image/png", provider: request.model.provider,
                                      modelID: request.model.id, elapsedSeconds: 2)
    }
}

private enum ProFixtures {
    /// A blue picture with a red square in the middle third: an object to select and a background around it.
    static func squarePNG(width: Int = 240, height: Int = 160) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.1, green: 0.25, blue: 0.75, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.9, green: 0.15, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: width / 3, y: height / 3, width: width / 3, height: height / 3))
        return ChatImageStudioState.pngData(from: context.makeImage()!)!
    }

    static func cgImage(_ data: Data) -> CGImage {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        return CGImageSourceCreateImageAtIndex(source, 0, nil)!
    }

    static func size(_ data: Data) -> CGSize? { ChatImageStudioState.pixelSize(of: data) }
}

@MainActor
private struct ProContext {
    let suiteName: String
    let defaults: UserDefaults
    let store: MiniBoxImageProviderStore
    let runner: StubImageRunner

    /// `env` stands in for the user's keys; the values are made up and never leave the test.
    init(env: [String: String] = [:]) {
        suiteName = "minibox.prism.studioPro.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        store = MiniBoxImageProviderStore(defaults: defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(),
                                          environmentProvider: { env })
        runner = StubImageRunner(answer: ProFixtures.squarePNG(width: 120, height: 80))
    }

    /// A state with the square picture open and no library on disk.
    func state(model: String? = nil) -> ChatImageStudioState {
        let state = ChatImageStudioState(store: store, runner: runner, defaults: defaults, library: nil)
        if let model { state.selectedModelID = model }
        state.load(imageData: ProFixtures.squarePNG(), sourceLabel: "Teste")
        return state
    }

    func tearDown() { defaults.removePersistentDomain(forName: suiteName) }
}

// MARK: - Mask

@Suite("Image Studio · Pro selection mask")
struct ImageStudioProMaskTests {
    @Test func polygonIsTopLeftOriginAndCombines() {
        let left = ImageStudioMask.polygon([CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0, y: 0.5)],
                                           width: 100, height: 80)
        #expect(left.value(at: CGPoint(x: 0.1, y: 0.1)) > 200)
        #expect(left.value(at: CGPoint(x: 0.9, y: 0.9)) == 0)
        #expect(abs(left.coverage - 0.25) < 0.03)
        let bounds = left.bounds ?? .zero
        #expect(abs(bounds.maxX - 0.5) < 0.03 && abs(bounds.maxY - 0.5) < 0.03)

        let right = ImageStudioMask.polygon([CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.5, y: 0.5)],
                                            width: 100, height: 80)
        let both = left.combined(with: right, .add)
        #expect(abs(both.coverage - 0.5) < 0.03)
        let back = both.combined(with: right, .subtract)
        #expect(back.value(at: CGPoint(x: 0.75, y: 0.25)) == 0)
        #expect(back.value(at: CGPoint(x: 0.25, y: 0.25)) > 200)
        #expect(left.combined(with: right, .replace) == right)
    }

    @Test func modifierKeysPickTheCombineMode() {
        #expect(ImageStudioMask.Combine(shift: false, option: false) == .replace)
        #expect(ImageStudioMask.Combine(shift: true, option: false) == .add)
        #expect(ImageStudioMask.Combine(shift: false, option: true) == .subtract)
    }

    @Test func invertFeatherAndExpand() {
        let square = ImageStudioMask.polygon([CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.7, y: 0.3), CGPoint(x: 0.7, y: 0.7), CGPoint(x: 0.3, y: 0.7)],
                                             width: 100, height: 100)
        let inverted = square.inverted
        #expect(inverted.value(at: CGPoint(x: 0.5, y: 0.5)) == 0)
        #expect(inverted.value(at: CGPoint(x: 0.05, y: 0.05)) == 255)
        #expect(inverted.inverted == square)

        // Feathering softens the edge: a pixel just outside picks up some selection, the middle stays full.
        let soft = square.feathered(4)
        #expect(soft.value(at: CGPoint(x: 0.5, y: 0.5)) > 240)
        #expect(soft.value(at: CGPoint(x: 0.285, y: 0.5)) > square.value(at: CGPoint(x: 0.285, y: 0.5)))

        let grown = square.expanded(by: 5)
        let shrunk = square.expanded(by: -5)
        #expect(grown.coverage > square.coverage)
        #expect(shrunk.coverage < square.coverage)
        #expect(grown.value(at: CGPoint(x: 0.27, y: 0.5)) > 128)
        #expect(shrunk.value(at: CGPoint(x: 0.32, y: 0.5)) < 128)
    }

    @Test func brushStrokeHardnessAndScaling() {
        let hard = ImageStudioMask.stroke([CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.8, y: 0.5)], radius: 0.05, hardness: 1, width: 200, height: 100)
        #expect(hard.value(at: CGPoint(x: 0.5, y: 0.5)) == 255)
        #expect(hard.value(at: CGPoint(x: 0.5, y: 0.1)) == 0)
        let soft = ImageStudioMask.stroke([CGPoint(x: 0.5, y: 0.5)], radius: 0.05, hardness: 0, width: 200, height: 100)
        let edge = soft.value(at: CGPoint(x: 0.55, y: 0.5))
        #expect(edge > 0 && edge < 255)

        let scaled = hard.scaled(width: 50, height: 25)
        #expect(scaled.width == 50 && scaled.height == 25)
        #expect(scaled.value(at: CGPoint(x: 0.5, y: 0.5)) > 200)
        let png = hard.pngData(size: CGSize(width: 400, height: 200))
        #expect(png.flatMap(ProFixtures.size) == CGSize(width: 400, height: 200))
    }

    @Test func floodFillTakesTheClickedColorOnly() {
        let image = ProFixtures.cgImage(ProFixtures.squarePNG())
        let mask = ImageStudioMask.floodFill(image, seed: CGPoint(x: 0.5, y: 0.5), tolerance: 40, width: 120, height: 80)
        #expect(mask.value(at: CGPoint(x: 0.5, y: 0.5)) == 255)
        #expect(mask.value(at: CGPoint(x: 0.1, y: 0.1)) == 0)
        #expect(abs(mask.coverage - 1.0 / 9.0) < 0.03)
    }

    @Test func workingSizeKeepsTheAspectAndCapsTheLongSide() {
        let big = ImageStudioMask.workingSize(for: CGSize(width: 4000, height: 2000))
        #expect(big.width == ImageStudioMask.workingSide && big.height == ImageStudioMask.workingSide / 2)
        let small = ImageStudioMask.workingSize(for: CGSize(width: 300, height: 200))
        #expect(small.width == 300 && small.height == 200)
    }
}

// MARK: - Keys, layers, routing

@Suite("Image Studio · Pro keys, layers and routing")
struct ImageStudioProLogicTests {
    private func key(_ characters: String, command: Bool = false, shift: Bool = false, option: Bool = false,
                     keyUp: Bool = false, repeating: Bool = false) -> ImageStudioKeyCommand? {
        ImageStudioKeyCommand.command(characters: characters, command: command, shift: shift, option: option, control: false,
                                      isKeyUp: keyUp, isRepeat: repeating)
    }

    @Test func toolLettersUndoAndSpacePan() {
        #expect(key("v") == .tool(.select))
        #expect(key("M") == .tool(.magic))
        #expect(key("b") == .tool(.brush))
        #expect(key("l") == .tool(.lasso))
        #expect(key("e") == .tool(.erase))
        #expect(key("c") == .tool(.crop))
        #expect(key("c", command: true) == nil, "⌘C stays copy")
        #expect(key("e", option: true) == nil)
        #expect(key("x") == nil)
        #expect(key("z", command: true) == .undo)
        #expect(key("z", command: true, shift: true) == .redo)
        #expect(key(" ") == .panBegin)
        #expect(key(" ", repeating: true) == nil)
        #expect(key(" ", keyUp: true) == .panEnd)
        #expect(key("\u{1b}") == .cancelLasso)
    }

    @Test func layersDrawFromTheHighestOpaqueVisibleLayer() {
        let a = UUID(), b = UUID(), c = UUID()
        let chain = [a, b, c]
        #expect(ImageStudioLayers.drawn(chain: chain, hidden: [], opacity: [:]).map(\.id) == [c])
        #expect(ImageStudioLayers.drawn(chain: chain, hidden: [c], opacity: [:]).map(\.id) == [b])
        let mixed = ImageStudioLayers.drawn(chain: chain, hidden: [], opacity: [c: 0.4])
        #expect(mixed.map(\.id) == [b, c])
        #expect(mixed.last?.opacity == 0.4)
        // The original is the base: hiding it does nothing.
        #expect(ImageStudioLayers.drawn(chain: chain, hidden: [a, b, c], opacity: [:]).map(\.id) == [a])
        #expect(ImageStudioLayers.drawn(chain: [], hidden: [], opacity: [:]).isEmpty)
    }

    @Test func undoStackClearsRedoOnANewStepAndKeepsALimit() {
        func snap(_ n: Int) -> ImageStudioCanvasSnapshot {
            ImageStudioCanvasSnapshot(versionIDs: [], selectedVersionID: nil, mask: ImageStudioMask(width: n, height: 1),
                                      hiddenLayers: [], layerOpacity: [:])
        }
        var stack = ImageStudioUndoStack()
        stack.record(snap(1))
        stack.record(snap(1))
        #expect(stack.undoSteps.count == 1, "the same step twice is one step")
        stack.record(snap(2))
        let back = stack.undo(from: snap(3))
        #expect(back == snap(2) && stack.canRedo)
        stack.record(snap(4))
        #expect(!stack.canRedo)
        for n in 10..<(10 + ImageStudioUndoStack.limit + 5) { stack.record(snap(n)) }
        #expect(stack.undoSteps.count == ImageStudioUndoStack.limit)
    }

    @Test func routerPrefersTheSelectedEngineThenAConnectedOneThenSuggests() throws {
        let gemini = try #require(MiniBoxImageModel.model(id: "gemini-3.1-flash-image-preview"))
        let soul = try #require(MiniBoxImageModel.model(id: "higgsfield/soul/v1.0/text-to-image"))
        let openAI = try #require(MiniBoxImageModel.model(id: "gpt-image-1.5"))
        let candidates = [soul, gemini, openAI]

        // Soul cannot use a mask, so "Trocar" goes to the first connected engine that can.
        #expect(ImageStudioAIRouter.route(.replace, selected: soul, candidates: candidates, isConnected: { _ in true }) == .ready(gemini))
        #expect(ImageStudioAIRouter.route(.replace, selected: soul, candidates: candidates,
                                          isConnected: { $0 == .openAI }) == .ready(openAI))
        // Nothing able is connected: the control names the engine to connect instead of a dead button.
        let blocked = ImageStudioAIRouter.route(.replace, selected: soul, candidates: candidates, isConnected: { $0 == .higgsfield })
        #expect(blocked == .needsProvider(suggested: gemini))
        #expect(blocked.model == nil)
        // Variations run anywhere, the selected engine first.
        #expect(ImageStudioAIRouter.route(.variations, selected: soul, candidates: candidates, isConnected: { _ in true }) == .ready(soul))
        // Upscale needs a 4K engine.
        let upscale = ImageStudioAIRouter.route(.upscale, selected: openAI, candidates: candidates, isConnected: { _ in true })
        #expect(upscale.model?.maxResolution == .ultra4K)
    }

    @Test func notesNeverInventAPriceOrATime() {
        #expect(ImageStudioAIRouter.costNote(.antigravity, usesHiggsfieldMCP: false).contains("Sem custo extra"))
        #expect(ImageStudioAIRouter.costNote(.gemini, usesHiggsfieldMCP: false) == "Cobrado na sua chave Gemini")
        for provider in MiniBoxImageProvider.allCases {
            #expect(!ImageStudioAIRouter.costNote(provider, usesHiggsfieldMCP: true).contains("$"))
        }
        #expect(ImageStudioAIRouter.timeNote(seconds: nil) == nil)
        #expect(ImageStudioAIRouter.timeNote(seconds: 14) != nil)
    }

    /// A running average that weighs the newest run 30%, so a slow first run fades.
    @Test func timingBookAveragesMeasuredRuns() {
        let suite = "minibox.prism.studioTimings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let book = ImageStudioTimingBook(defaults: defaults)
        #expect(book.average("m") == nil)
        book.record("m", seconds: 10)
        book.record("m", seconds: 20)
        #expect(abs((book.average("m") ?? 0) - 13) < 0.01)
        book.record("m", seconds: .nan)
        #expect(abs((book.average("m") ?? 0) - 13) < 0.01, "a broken measure is ignored")
    }

    @Test func everyActionHasPortugueseCopyAndAValidSymbol() {
        for action in ImageStudioAIAction.allCases {
            #expect(!action.title.isEmpty && !action.detail.isEmpty)
            #expect(NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil) != nil, "\(action.symbol)")
            #expect(!action.instruction(prompt: "um capacete azul", light: nil, aspect: "16:9").isEmpty)
        }
        for tool in ImageStudioTool.allCases {
            #expect(NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil) != nil, "\(tool.symbol)")
            #expect(ImageStudioTool.forKey(tool.key) == tool)
        }
    }
}

// MARK: - On-device image ops

@Suite("Image Studio · Pro on-device edits")
struct ImageStudioProImageOpsTests {
    @Test func adjustmentsChangeThePictureAndIdentityKeepsIt() throws {
        let image = ProFixtures.cgImage(ProFixtures.squarePNG())
        #expect(ImageStudioAdjustments.identity.isIdentity)
        var brighter = ImageStudioAdjustments()
        brighter.exposure = 1
        #expect(!brighter.isIdentity)
        #expect(brighter.summary == "Ajustes: exposição +1,0 EV")
        let out = try #require(brighter.apply(to: image))
        #expect(out.width == image.width && out.height == image.height)
        let before = try #require(ChatImageStudioState.pngData(from: image))
        let after = try #require(ChatImageStudioState.pngData(from: out))
        #expect(before != after)
    }

    @Test func cutoutMakesTheOutsideTransparent() throws {
        let data = ProFixtures.squarePNG()
        let image = ProFixtures.cgImage(data)
        #expect(!ImageStudioImageOps.hasTransparency(data))
        let mask = ImageStudioMask.polygon([CGPoint(x: 0.25, y: 0.25), CGPoint(x: 0.75, y: 0.25), CGPoint(x: 0.75, y: 0.75), CGPoint(x: 0.25, y: 0.75)],
                                           width: image.width, height: image.height)
        let cut = try #require(ImageStudioImageOps.cutout(image, mask: mask))
        let png = try #require(ChatImageStudioState.pngData(from: cut))
        #expect(ImageStudioImageOps.hasTransparency(png))
    }

    @Test func outpaintCanvasGrowsToTheRatioAndMasksTheNewArea() throws {
        let image = ProFixtures.cgImage(ProFixtures.squarePNG(width: 240, height: 160))
        let wide = try #require(ImageStudioImageOps.outpaintCanvas(image, ratio: 16.0 / 9.0))
        #expect(abs(wide.size.width / wide.size.height - 16.0 / 9.0) < 0.02)
        #expect(wide.size.height == 160)
        let mask = try #require(ImageStudioMask(image: ProFixtures.cgImage(wide.mask)))
        #expect(mask.value(at: CGPoint(x: 0.01, y: 0.5)) > 200, "the new strip is painted")
        #expect(mask.value(at: CGPoint(x: 0.5, y: 0.5)) < 50, "the picture is kept")
        // The same ratio still grows, so Expandir never returns the same frame.
        let same = try #require(ImageStudioImageOps.outpaintCanvas(image, ratio: 1.5))
        #expect(same.size.width > 240)
    }

    @Test func compositeMixesLayersByOpacity() throws {
        let base = ProFixtures.squarePNG()
        let top = ProFixtures.squarePNG()
        let mixed = try #require(ImageStudioImageOps.composite([(base, 1), (top, 0.5)]))
        #expect(ProFixtures.size(mixed) == CGSize(width: 240, height: 160))
    }
}

// MARK: - State

@Suite("Image Studio · Pro state")
@MainActor
struct ImageStudioProStateTests {
    @Test func lassoSelectsAndUndoRedoWalkTheSelection() {
        let ctx = ProContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        #expect(state.selectedVersion != nil)
        #expect(!state.hasSelection)

        state.selectTool(.lasso)
        #expect(state.pro.tool == .lasso)
        state.pro.lassoPoints = [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.5, y: 0.1), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.1, y: 0.5)]
        state.finishLasso(combine: .replace)
        #expect(state.hasSelection && state.hasMask)
        #expect(state.pro.lassoPoints.isEmpty)
        #expect(state.pro.maskTint != nil && state.pro.maskOutline != nil)
        #expect(state.selectionSummary?.contains("% da imagem") == true)

        state.invertSelection()
        #expect(state.pro.mask?.value(at: CGPoint(x: 0.9, y: 0.9)) == 255)
        state.undo()
        #expect(state.pro.mask?.value(at: CGPoint(x: 0.9, y: 0.9)) == 0)
        state.undo()
        #expect(!state.hasSelection)
        #expect(state.pro.maskTint == nil)
        state.redo()
        #expect(state.hasSelection)
        state.clearSelection()
        #expect(!state.hasMask)
    }

    @Test func brushAddsAndEraserTakesAway() {
        let ctx = ProContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        state.selectTool(.brush)
        #expect(state.isMaskBrushActive)
        state.maskBrushRadius = 14
        state.beginMaskStroke(at: CGPoint(x: 0.2, y: 0.5), imageWidth: 240)
        state.continueMaskStroke(to: CGPoint(x: 0.8, y: 0.5))
        state.commitBrushStroke(subtract: false)
        #expect(state.pro.mask?.value(at: CGPoint(x: 0.5, y: 0.5)) ?? 0 > 200)
        #expect(state.maskStrokes.isEmpty, "the stroke became selection")

        state.selectTool(.erase)
        state.beginMaskStroke(at: CGPoint(x: 0.5, y: 0.3), imageWidth: 240)
        state.continueMaskStroke(to: CGPoint(x: 0.5, y: 0.7))
        state.commitBrushStroke(subtract: true)
        #expect(state.pro.mask?.value(at: CGPoint(x: 0.5, y: 0.5)) ?? 255 < 60)
        #expect(state.pro.mask?.value(at: CGPoint(x: 0.25, y: 0.5)) ?? 0 > 200)
    }

    @Test func magicSelectPicksTheClickedObject() async {
        let ctx = ProContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        await state.magicSelect(at: CGPoint(x: 0.5, y: 0.5), combine: .replace)?.value
        #expect(state.hasSelection)
        #expect(state.pro.mask?.value(at: CGPoint(x: 0.5, y: 0.5)) ?? 0 > 128)
        #expect(state.pro.mask?.value(at: CGPoint(x: 0.05, y: 0.05)) ?? 255 < 128)
        #expect(state.pro.maskSource != nil)
        #expect(!state.pro.isFindingSubject)
    }

    @Test func aiActionWithoutAProviderOffersOneAndNeverRuns() async {
        let ctx = ProContext()
        defer { ctx.tearDown() }
        let state = ctx.state(model: "higgsfield/soul/v1.0/text-to-image")
        state.pro.lassoPoints = [CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.7, y: 0.3), CGPoint(x: 0.7, y: 0.7)]
        state.finishLasso(combine: .replace)
        let route = state.route(for: .erase)
        guard case .needsProvider(let suggested) = route else {
            Issue.record("expected a provider to connect, got \(route)")
            return
        }
        #expect(suggested.supportsMask)
        #expect(state.blocker(for: .erase) != nil)
        let task = state.runAIAction(.erase, session: nil)
        #expect(task == nil)
        #expect(state.providerNeedingKey == suggested.provider)
        #expect(ctx.runner.requests.isEmpty)
    }

    @Test func eraseSendsTheSelectionAsAMaskAndAddsALayer() async throws {
        let ctx = ProContext(env: ["GEMINI_API_KEY": "test-gemini"])
        defer { ctx.tearDown() }
        let state = ctx.state(model: "gemini-3.1-flash-image-preview")
        let original = try #require(state.selectedVersion)
        #expect(state.blocker(for: .erase) == "Selecione a área: M, L ou B")
        state.pro.lassoPoints = [CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.7, y: 0.3), CGPoint(x: 0.7, y: 0.7), CGPoint(x: 0.3, y: 0.7)]
        state.finishLasso(combine: .replace)
        #expect(state.blocker(for: .erase) == nil)
        #expect(state.estimateNote(for: try #require(state.route(for: .erase).model)).contains("Gemini"))

        await state.runAIAction(.erase, session: nil)?.value
        let request = try #require(ctx.runner.requests.first)
        #expect(request.model.provider == .gemini)
        #expect(request.sourceImageData == original.imageData)
        let mask = try #require(request.maskImageData.flatMap { ImageStudioMask(image: ProFixtures.cgImage($0)) })
        #expect(mask.value(at: CGPoint(x: 0.5, y: 0.5)) > 200)
        #expect(mask.value(at: CGPoint(x: 0.05, y: 0.05)) < 50)
        #expect(ProFixtures.size(try #require(request.maskImageData)) == CGSize(width: 240, height: 160))

        #expect(state.versions.count == 2)
        #expect(state.selectedVersion?.parentVersionID == original.id)
        #expect(!state.hasSelection, "the selection is used up by the edit")
        #expect(state.pro.runningAction == nil)
        #expect(state.layerChain.map(\.id) == [original.id, state.selectedVersion!.id])
        // The time of this Mac is measured, not invented.
        #expect(state.estimateNote(for: request.model).contains("s"))

        state.undo()
        #expect(state.selectedVersion?.id == original.id)
        #expect(state.versions.count == 1)
        state.redo()
        #expect(state.versions.count == 2)
    }

    @Test func replaceAsksForWordsFirstThenRuns() async throws {
        let ctx = ProContext(env: ["GEMINI_API_KEY": "test-gemini"])
        defer { ctx.tearDown() }
        let state = ctx.state(model: "gemini-3.1-flash-image-preview")
        state.pro.lassoPoints = [CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.7, y: 0.3), CGPoint(x: 0.7, y: 0.7)]
        state.finishLasso(combine: .replace)
        state.prompt = ""
        #expect(state.runAIAction(.replace, session: nil) == nil)
        #expect(state.pro.promptRequest == .replace)
        #expect(ctx.runner.requests.isEmpty)

        state.prompt = "um capacete azul"
        await state.runAIAction(.replace, prompt: state.prompt, session: nil)?.value
        #expect(state.pro.promptRequest == nil)
        #expect(state.prompt.isEmpty)
        #expect(ctx.runner.requests.first?.prompt.contains("um capacete azul") == true)
    }

    @Test func expandAndUpscaleShapeTheRequest() async throws {
        let ctx = ProContext(env: ["GEMINI_API_KEY": "test-gemini"])
        defer { ctx.tearDown() }
        let state = ctx.state(model: "gemini-3.1-flash-image-preview")
        state.pro.expandAspect = .sixteenNine
        await state.runAIAction(.expand, session: nil)?.value
        let expand = try #require(ctx.runner.requests.first)
        let size = try #require(expand.sourceImageData.flatMap(ProFixtures.size))
        #expect(abs(size.width / size.height - 16.0 / 9.0) < 0.02)
        #expect(expand.maskImageData != nil)

        await state.runAIAction(.upscale, session: nil)?.value
        let upscale = try #require(ctx.runner.requests.last)
        #expect(upscale.resolution == .ultra4K)
    }

    @Test func layersHideMixAndFlatten() async throws {
        let ctx = ProContext(env: ["GEMINI_API_KEY": "test-gemini"])
        defer { ctx.tearDown() }
        let state = ctx.state(model: "gemini-3.1-flash-image-preview")
        let original = try #require(state.selectedVersion)
        await state.runAIAction(.variations, session: nil)?.value
        let top = try #require(state.selectedVersion)
        #expect(!state.isLayerMix)
        state.setLayerOpacity(top.id, 0.5)
        #expect(state.isLayerMix)
        #expect(state.drawnLayers.map(\.version.id) == [original.id, top.id])
        state.undo()
        #expect(!state.isLayerMix, "opacity is a step of the history too")
        state.redo()
        state.toggleLayer(top.id)
        #expect(state.drawnLayers.map(\.version.id) == [original.id])
        state.toggleLayer(top.id)
        let flat = await state.flattenLayers()
        #expect(flat != nil)
        #expect(state.selectedVersion?.id == flat?.id)
        #expect(!state.isLayerMix)
    }

    @Test func adjustmentsBecomeAVersion() async throws {
        let ctx = ProContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        state.pro.adjustments.contrast = 0.5
        state.pro.adjustments.vignette = 0.6
        let adjusted = await state.applyAdjustments()
        #expect(adjusted != nil)
        #expect(state.versions.count == 2)
        #expect(state.pro.adjustments.isIdentity, "the sliders start over on the new version")
    }

    @Test func isolateAndRemoveBackgroundGiveTransparentPNGs() async throws {
        let ctx = ProContext()
        defer { ctx.tearDown() }
        let state = ctx.state()
        state.pro.lassoPoints = [CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.7, y: 0.3), CGPoint(x: 0.7, y: 0.7), CGPoint(x: 0.3, y: 0.7)]
        state.finishLasso(combine: .replace)
        let isolated = try #require(await state.isolateSelection())
        #expect(ImageStudioImageOps.hasTransparency(isolated.imageData))

        // Vision may or may not find a subject in a flat drawing; either way the state ends clean and honest.
        state.undo()
        await state.removeBackground()?.value
        #expect(!state.pro.isFindingSubject)
        #expect(!state.isApplyingEdit)
        if let last = state.versions.last, last.id != state.versions.first?.id, state.lastError == nil {
            #expect(ImageStudioImageOps.hasTransparency(last.imageData))
        }
    }

    @Test func toolsFollowTheVersionAndCropResetsTheTool() {
        let ctx = ProContext()
        defer { ctx.tearDown() }
        let state = ChatImageStudioState(store: ctx.store, runner: ctx.runner, defaults: ctx.defaults, library: nil)
        state.selectTool(.magic)
        #expect(state.pro.tool == .select, "no picture, no tool")
        #expect(state.perform(.tool(.magic)) == false)
        state.load(imageData: ProFixtures.squarePNG(), sourceLabel: "Teste")
        #expect(state.perform(.tool(.magic)))
        #expect(state.pro.tool == .magic && state.pro.inspectorTab == .selection)
        state.selectTool(.crop)
        #expect(state.cropRect != nil)
        state.selectTool(.select)
        #expect(state.cropRect == nil)
        #expect(state.perform(.panBegin) && state.pro.isSpacePanning)
        state.perform(.panEnd)
        #expect(!state.pro.isSpacePanning)
    }

    /// W16Y: the pan is limited by the viewport (all the free room), not by the fitted box. A 400×300 fit in a
    /// 400×300 viewport keeps the old numbers; in a wider viewport the picture moves only where it passes the viewport.
    @Test func panStaysInsideTheZoomedPicture() {
        let fit = CGSize(width: 400, height: 300)
        #expect(ImageStudioViewport.clampPan(CGSize(width: 900, height: -900), fit: fit, viewport: fit, zoom: 2) == CGSize(width: 200, height: -150))
        #expect(ImageStudioViewport.clampPan(CGSize(width: 50, height: 50), fit: fit, viewport: fit, zoom: 1) == .zero)
        let wide = CGSize(width: 700, height: 300)
        #expect(ImageStudioViewport.clampPan(CGSize(width: 900, height: -900), fit: fit, viewport: wide, zoom: 2) == CGSize(width: 50, height: -150))
    }
}

// MARK: - Layout

@Suite("Image Studio · Pro layout")
struct ImageStudioProLayoutTests {
    @Test func toolsAndInspectorTakeTheirColumnsWithoutOverlap() throws {
        let canvas = CGSize(width: 1180, height: 820)
        let layout = ImageStudioCanvasLayout.make(canvas: canvas, imageAspect: 1.5, showsRail: true, showsStrip: true,
                                                  showsTools: true, inspector: ImageStudioCanvasLayout.inspectorWidth)
        let tools = try #require(layout.tools)
        let panel = try #require(layout.inspector)
        let rail = try #require(layout.rail)
        #expect(tools.maxX < layout.hero.minX)
        #expect(layout.hero.maxX <= panel.minX)
        #expect(panel.maxX <= rail.minX)
        #expect(panel.width == ImageStudioCanvasLayout.inspectorWidth)
        #expect(layout.hero.width > 400)

        let plain = ImageStudioCanvasLayout.make(canvas: canvas, imageAspect: 1.5, showsRail: true, showsStrip: true)
        #expect(plain.tools == nil && plain.inspector == nil)
        #expect(plain.heroArea.width > layout.heroArea.width)
    }
}
