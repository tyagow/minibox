import AppKit
import CoreGraphics
import ImageIO
import MiniBoxCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Model

/// One picture in the Studio history. `Original` is always first; every edit points at the version it came from.
public struct ImageStudioVersion: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let imageData: Data
    public let label: String
    public let prompt: String?
    public let modelDisplayName: String
    /// Nil for an imported picture.
    public let provider: MiniBoxImageProvider?
    public let createdAt: Date
    public let parentVersionID: UUID?

    public init(
        id: UUID = UUID(),
        imageData: Data,
        label: String,
        prompt: String? = nil,
        modelDisplayName: String,
        provider: MiniBoxImageProvider? = nil,
        createdAt: Date = Date(),
        parentVersionID: UUID? = nil
    ) {
        self.id = id
        self.imageData = imageData
        self.label = label
        self.prompt = prompt
        self.modelDisplayName = modelDisplayName
        self.provider = provider
        self.createdAt = createdAt
        self.parentVersionID = parentVersionID
    }

    public var isOriginal: Bool { parentVersionID == nil }
}

/// A one-click instruction in the creative strip.
public struct ImageStudioPreset: Identifiable, Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        /// Runs the image engine on the selected version.
        case image
        /// Asks the normal Veto Chat, which renders live HTML in the conversation.
        case chatHTML
    }

    public let id: String
    public let title: String
    public let symbol: String
    public let prompt: String
    public let target: Target

    public static let all: [ImageStudioPreset] = [
        .init(id: "cinema", title: "Cinema Soul", symbol: "film",
              prompt: "Transforme em um still cinematográfico: luz de cinema, contraste suave, grão fino de película, cores ricas e profundidade de campo natural. Preserve a composição e as pessoas.",
              target: .image),
        .init(id: "scene", title: "Trocar cenário", symbol: "photo.on.rectangle.angled",
              prompt: "Troque o cenário de fundo por um ambiente novo e coerente com a luz do objeto principal. Mantenha o objeto principal intacto.",
              target: .image),
        .init(id: "background", title: "Remover fundo", symbol: "person.crop.rectangle",
              prompt: "Remova o fundo por completo e deixe só o objeto principal sobre fundo branco liso, com bordas limpas.",
              target: .image),
        .init(id: "mockup", title: "Mockup 3D", symbol: "cube.transparent",
              prompt: "Coloque esta imagem como tela de um mockup 3D realista (notebook ou celular) em uma mesa de estúdio com luz suave.",
              target: .image),
        .init(id: "html", title: "Redesenhar UI (HTML)", symbol: "chevron.left.forwardslash.chevron.right",
              prompt: "Redesenhe a interface desta imagem como uma página HTML única e completa: CSS embutido, layout responsivo, tipografia limpa e tema escuro. Responda com um único bloco ```html.",
              target: .chatHTML),
        .init(id: "light", title: "Luz & nitidez", symbol: "sun.max",
              prompt: "Melhore luz, exposição e nitidez: recupere detalhes nas sombras, equilibre o branco e aumente a definição sem artefatos.",
              target: .image)
    ]
}

/// The short engine names the Studio shows. The ids come from `MiniBoxImageModel.catalog`.
enum ImageStudioCatalog {
    static func shortName(_ model: MiniBoxImageModel) -> String {
        switch model.id {
        case "gemini-2.5-flash-image": "2.5 Flash"
        case "gemini-3.1-flash-image-preview": "3.1 Flash 4K"
        case "gemini-3-pro-image-preview": "3 Pro 4K"
        case "higgsfield/soul/v1.0/text-to-image": "Soul v1.0"
        case "flux-pro": "Flux Pro"
        case "recraft": "Recraft"
        case "ideogram": "Ideogram"
        case "gpt-image-1.5": "GPT Image 1.5"
        default: model.displayName
        }
    }

    static let aspectRatios: [MiniBoxImageAspectRatio] = [.auto, .square, .landscape16x9, .portrait9x16, .fourByFive]

    static func ratioLabel(_ ratio: MiniBoxImageAspectRatio) -> String { ratio.label }

    /// The engines of the cinema dial, in the order Tiago reaches for them.
    static let dialModelIDs = [
        "higgsfield/soul/v1.0/text-to-image", "gemini-3-pro-image-preview", "gemini-2.5-flash-image",
        "flux-pro", "recraft", "ideogram", "gpt-image-1.5"
    ]

    static var dialModels: [MiniBoxImageModel] { dialModelIDs.compactMap(MiniBoxImageModel.model(id:)) }

    /// The name on the dial and on a branch: "Gemini 3 Pro 4K", "Higgsfield Soul", "GPT Image 1.5".
    static func dialName(_ model: MiniBoxImageModel) -> String {
        switch model.id {
        case "higgsfield/soul/v1.0/text-to-image": "Higgsfield Soul v1.0"
        case "gemini-3-pro-image-preview": "Gemini 3 Pro 4K"
        case "gemini-2.5-flash-image": "Gemini 2.5 Flash"
        case "gemini-3.1-flash-image-preview": "Gemini 3.1 Flash 4K"
        case "flux-pro": "Higgsfield Flux Pro"
        case "recraft": "Recraft"
        case "ideogram": "Ideogram"
        case "gpt-image-1.5": "OpenAI GPT Image 1.5"
        default: model.displayName
        }
    }
}

/// The lens of the cinema dial. Each one adds a short camera direction to the prompt.
public enum ImageStudioLens: String, CaseIterable, Identifiable, Sendable {
    case auto, wide35, normal50, anamorphic85

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: "Auto"
        case .wide35: "35mm"
        case .normal50: "50mm"
        case .anamorphic85: "85mm Anamórfica"
        }
    }

    /// Nil for Auto: the engine chooses.
    public var direction: String? {
        switch self {
        case .auto: nil
        case .wide35: "lente 35mm, campo amplo, perspectiva natural de rua"
        case .normal50: "lente 50mm, perspectiva do olho humano, fundo levemente desfocado"
        case .anamorphic85: "lente anamórfica 85mm, bokeh oval, compressão de retrato, flares horizontais sutis"
        }
    }
}

/// The light of the cinema dial. Each one adds a short lighting direction to the prompt.
public enum ImageStudioLight: String, CaseIterable, Identifiable, Sendable {
    case natural, goldenRim, studioSoftbox, neonRain

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .natural: "Natural"
        case .goldenRim: "Golden Rim"
        case .studioSoftbox: "Studio Softbox"
        case .neonRain: "Neon Chuva"
        }
    }

    /// Nil for Natural: the light of the picture stays.
    public var direction: String? {
        switch self {
        case .natural: nil
        case .goldenRim: "luz de recorte dourada (golden rim light) contornando o assunto, hora dourada"
        case .studioSoftbox: "luz de estúdio com softbox grande e suave, sombras macias, fundo limpo"
        case .neonRain: "noite chuvosa com reflexos de neon no asfalto molhado, ciano e magenta suaves"
        }
    }
}

// MARK: - State

/// Everything the Image Studio knows: the versions, the selection, the mask, the engine and the job that runs.
@MainActor
@Observable
public final class ChatImageStudioState {
    /// The same key Settings uses, so both show one resolution.
    public static let resolutionDefaultsKey = MiniBoxImageProviderStore.resolutionDefaultsKey

    public private(set) var versions: [ImageStudioVersion] = []
    public var selectedVersionID: UUID?
    public var compareVersionID: UUID?
    public var isComparingBeforeAfter = false
    public var splitPosition: CGFloat = 0.5 {
        didSet {
            let clamped = Self.clampSplit(splitPosition)
            if clamped != splitPosition { splitPosition = clamped }
        }
    }
    public private(set) var sourceLabel = "Imagem"
    /// 1 = fit. The canvas multiplies its fitted size by this value.
    public var zoom: CGFloat = 1

    // Inpainting mask
    public var isMaskBrushActive = false
    public var maskBrushRadius: CGFloat = 28
    /// Strokes in image space, 0...1 on both axes, so the mask stays exact at any zoom.
    public private(set) var maskStrokes: [[CGPoint]] = []
    /// The brush radius of each stroke, as a fraction of the image width.
    public private(set) var maskStrokeWidths: [CGFloat] = []

    // Engine
    public var selectedModelID: String {
        didSet { if oldValue != selectedModelID { store.selectedModelID = selectedModelID } }
    }
    public var aspectRatio: MiniBoxImageAspectRatio {
        didSet { if oldValue != aspectRatio { store.selectedAspectRatio = aspectRatio } }
    }
    public var resolution: MiniBoxImageResolution {
        didSet { if oldValue != resolution { store.defaultResolution = resolution } }
    }

    // Cinema dial
    public var lens: ImageStudioLens = .auto
    public var light: ImageStudioLight = .natural
    /// The glass drawer on the right with the conversation and its live HTML.
    public var isChatDrawerOpen = false
    public var prompt = ""
    public private(set) var isGenerating = false
    public private(set) var progressMessage: String?
    public private(set) var lastError: String?
    /// The provider that needs a key after the last attempt, so the view can offer "Configurar chave".
    public private(set) var providerNeedingKey: MiniBoxImageProvider?
    public private(set) var lastElapsedSeconds: Double?
    @ObservationIgnored public private(set) var activeTask: Task<Void, Never>?
    @ObservationIgnored private var jobToken = 0

    @ObservationIgnored let store: MiniBoxImageProviderStore
    @ObservationIgnored private let engine: MiniBoxImageGenerationEngine
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var pasteboard: NSPasteboard = .general
    @ObservationIgnored var saveFolder: URL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("MiniBox", isDirectory: true).appendingPathComponent("Estudio", isDirectory: true)
        ?? FileManager.default.temporaryDirectory

    public init(
        store: MiniBoxImageProviderStore = .shared,
        engine: MiniBoxImageGenerationEngine? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.store = store
        self.engine = engine ?? MiniBoxImageGenerationEngine(store: store)
        self.defaults = defaults
        selectedModelID = store.selectedModelID
        aspectRatio = store.selectedAspectRatio
        resolution = store.defaultResolution
    }

    // MARK: Versions

    public var original: ImageStudioVersion? { versions.first }
    public var selectedVersion: ImageStudioVersion? {
        versions.first { $0.id == selectedVersionID } ?? versions.last
    }
    /// The "before" side: the chosen compare version, else the parent of the selection, else the original.
    public var compareVersion: ImageStudioVersion? {
        if let id = compareVersionID, id != selectedVersion?.id, let match = versions.first(where: { $0.id == id }) { return match }
        if let parent = selectedVersion?.parentVersionID { return versions.first { $0.id == parent } }
        return selectedVersion?.isOriginal == true ? nil : original
    }
    public var canCompare: Bool { compareVersion != nil }

    /// The other generations that float beside the hero picture, newest last, at most three.
    /// The original joins only when it is the one other version.
    public var branchVersions: [ImageStudioVersion] {
        guard versions.count >= 2, let selected = selectedVersion else { return [] }
        let others = versions.filter { $0.id != selected.id }
        let edits = others.filter { !$0.isOriginal }
        return Array((edits.isEmpty ? others : edits).suffix(3))
    }

    /// The four pictures of the contact sheet: the original and the three newest edits.
    public var contactSheetVersions: [ImageStudioVersion] {
        guard let original else { return [] }
        return [original] + versions.dropFirst().suffix(3)
    }

    /// The prompt with the lens and light of the dial, so one click directs the shot.
    public func enrichedPrompt(_ text: String) -> String {
        let directions = [lens.direction, light.direction].compactMap { $0 }
        guard !directions.isEmpty else { return text }
        return text + "\nDireção de cinema: " + directions.joined(separator: "; ") + "."
    }

    /// Starts over with one picture as `Original`.
    public func load(_ handoff: MiniBoxImageStudioHandoff) {
        load(imageData: handoff.imagePNGData, sourceLabel: handoff.sourceLabel)
        if let initial = handoff.initialPrompt { prompt = initial }
    }

    public func load(imageData: Data, sourceLabel: String) {
        cancel()
        let original = ImageStudioVersion(imageData: imageData, label: "Original", modelDisplayName: sourceLabel)
        versions = [original]
        selectedVersionID = original.id
        compareVersionID = nil
        isComparingBeforeAfter = false
        splitPosition = 0.5
        zoom = 1
        clearMask()
        self.sourceLabel = sourceLabel
        lastError = nil
        providerNeedingKey = nil
        progressMessage = nil
    }

    func openLatestCapture() async {
        dismissError()
        let result = await MiniBoxMCPRegistry.shared.invoke(name: "snapshot_latest", arguments: ["limit": 1])
        guard selectedVersion == nil, !isGenerating else { return }
        guard let result, !result.isError,
              let rows = MiniBoxMCPRegistry.decodeArguments(result.text)["screenshots"] as? [[String: Any]],
              let path = rows.first?["path"] as? String else {
            lastError = "Nenhuma captura salva. Use ⌘⇧X ou escolha uma imagem."
            return
        }
        openImage(at: URL(fileURLWithPath: path))
    }

    func openImage(at url: URL) {
        dismissError()
        guard let image = NSImage(contentsOf: url), let data = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: data), let png = bitmap.representation(using: .png, properties: [:]) else {
            lastError = "Não foi possível abrir essa imagem."
            return
        }
        load(imageData: png, sourceLabel: url.lastPathComponent)
    }

    public func select(_ id: UUID) {
        guard versions.contains(where: { $0.id == id }) else { return }
        selectedVersionID = id
        compareVersionID = nil
        if selectedVersion?.isOriginal == true { isComparingBeforeAfter = false }
    }

    /// Adds an edit made from `parentID` and selects it. Labels count up: v1, v2, v3.
    @discardableResult
    public func appendVersion(
        imageData: Data,
        prompt: String,
        model: MiniBoxImageModel,
        parentID: UUID?
    ) -> ImageStudioVersion {
        let version = ImageStudioVersion(
            imageData: imageData,
            label: parentID == nil ? "Original" : "v\(versions.count)",
            prompt: prompt,
            modelDisplayName: model.displayName,
            provider: model.provider,
            parentVersionID: parentID
        )
        versions.append(version)
        selectedVersionID = version.id
        compareVersionID = parentID
        isComparingBeforeAfter = parentID != nil
        if parentID == nil { sourceLabel = ImageStudioCatalog.dialName(model) }
        splitPosition = 0.5
        return version
    }

    nonisolated static func clampSplit(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 0.5 }
        return min(0.95, max(0.05, value))
    }

    // MARK: Zoom

    public func zoomIn() { zoom = min(8, (zoom * 1.25 * 100).rounded() / 100) }
    public func zoomOut() { zoom = max(0.25, (zoom / 1.25 * 100).rounded() / 100) }
    public func zoomToFit() { zoom = 1 }

    // MARK: Mask

    public var hasMask: Bool { maskStrokes.contains { !$0.isEmpty } }

    /// Begins a stroke at a normalized image point. `imageWidth` turns the brush radius into image space.
    public func beginMaskStroke(at point: CGPoint, imageWidth: CGFloat) {
        maskStrokes.append([Self.clampUnit(point)])
        maskStrokeWidths.append(maskBrushRadius / max(1, imageWidth))
    }

    public func continueMaskStroke(to point: CGPoint) {
        guard !maskStrokes.isEmpty else { return }
        let next = Self.clampUnit(point)
        if let last = maskStrokes[maskStrokes.count - 1].last, hypot(last.x - next.x, last.y - next.y) < 0.0015 { return }
        maskStrokes[maskStrokes.count - 1].append(next)
    }

    public func clearMask() {
        maskStrokes = []
        maskStrokeWidths = []
    }

    nonisolated static func clampUnit(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(1, max(0, point.x.isFinite ? point.x : 0)), y: min(1, max(0, point.y.isFinite ? point.y : 0)))
    }

    /// A black picture with the painted area in white, at `size` pixels. Nil without strokes.
    public func renderMaskPNGData(size: CGSize) -> Data? {
        Self.renderMask(strokes: maskStrokes, radii: maskStrokeWidths, size: size)
    }

    nonisolated static func renderMask(strokes: [[CGPoint]], radii: [CGFloat], size: CGSize) -> Data? {
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width > 0, height > 0, strokes.contains(where: { !$0.isEmpty }),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Strokes are top-left; CoreGraphics is bottom-left.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setStrokeColor(gray: 1, alpha: 1)
        context.setFillColor(gray: 1, alpha: 1)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setShouldAntialias(false)
        for (index, stroke) in strokes.enumerated() where !stroke.isEmpty {
            let radius = max(1, (index < radii.count ? radii[index] : 0.02) * CGFloat(width))
            let points = stroke.map { CGPoint(x: $0.x * CGFloat(width), y: $0.y * CGFloat(height)) }
            if points.count == 1 {
                context.fillEllipse(in: CGRect(x: points[0].x - radius, y: points[0].y - radius, width: radius * 2, height: radius * 2))
            } else {
                context.setLineWidth(radius * 2)
                context.addLines(between: points)
                context.strokePath()
            }
        }
        guard let image = context.makeImage() else { return nil }
        return pngData(from: image)
    }

    nonisolated static func pngData(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    nonisolated static func pixelSize(of data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    // MARK: Engine

    public var selectedModel: MiniBoxImageModel {
        MiniBoxImageModel.model(id: selectedModelID) ?? .defaultModel
    }

    func refreshImageAccount() {
        if defaults.object(forKey: MiniBoxImageProviderStore.imageModelDefaultsKey) == nil, store.usesHiggsfieldMCP {
            selectedModelID = store.selectedModelID
        }
    }

    public func isConfigured(_ provider: MiniBoxImageProvider) -> Bool { store.isConfigured(provider) }

    /// Picks a model and keeps the resolution inside what it can make.
    public func selectModel(_ model: MiniBoxImageModel) {
        selectedModelID = model.id
        if resolution == .ultra4K, model.maxResolution != .ultra4K { resolution = model.maxResolution }
    }

    /// Edits the selected version (or makes a new picture) with the selected engine.
    /// The result becomes the next version, and the conversation gets one short line about it.
    @discardableResult
    public func generateOrEdit(prompt rawPrompt: String, session: PrismCardSession?) -> Task<Void, Never>? {
        let text = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            lastError = MiniBoxImageGenerationError.emptyPrompt.errorDescription
            return nil
        }
        let base = selectedVersion
        cancel()

        let model = selectedModel
        let reference = base.map { MiniBoxImageReference(data: $0.imageData,
                                                        mimeType: MiniBoxImageGenerationEngine.detectImageMimeType($0.imageData)) }
        let mask: Data? = model.supportsMask && hasMask
            ? base.flatMap { Self.pixelSize(of: $0.imageData) }.flatMap { renderMaskPNGData(size: $0) }
            : nil
        let directed = enrichedPrompt(text)
        let request = MiniBoxImageEditRequest(
            prompt: mask == nil ? directed : directed + "\nAltere só a área marcada na máscara (branco = editar, preto = manter).",
            model: model,
            aspectRatio: aspectRatio,
            resolution: model.maxResolution == .ultra4K ? resolution : min(resolution, model.maxResolution),
            sourceImageData: model.supportsEdit ? base?.imageData : nil,
            sourceImageMimeType: model.supportsEdit ? reference?.mimeType : nil,
            maskImageData: mask,
            maskImageMimeType: mask == nil ? nil : "image/png",
            referenceImages: model.supportsEdit ? [] : [reference].compactMap { $0 }
        )

        jobToken &+= 1
        let token = jobToken
        isGenerating = true
        lastError = nil
        providerNeedingKey = nil
        progressMessage = "Enviando para \(model.provider.shortName)…"
        prompt = ""
        let engine = self.engine
        let profile = session?.resolvedExecutionProfile(for: .quickSummary) ?? PrismConfigStore.shared.routing.summary
        let parentID = base?.id

        let onProgress: @Sendable (MiniBoxImageProgress) -> Void = { [weak self] progress in
            Task { @MainActor in
                guard let self, self.jobToken == token, self.isGenerating else { return }
                self.progressMessage = progress.message
            }
        }
        let task = Task { @MainActor [weak self] in
            do {
                let result = try await engine.generateOrEdit(request, modelProfile: profile, onProgress: onProgress)
                try Task.checkCancellation()
                guard let self, self.jobToken == token else { return }
                let version = self.appendVersion(imageData: result.imageData, prompt: text, model: model, parentID: parentID)
                self.lastElapsedSeconds = result.elapsedSeconds
                if mask != nil { self.clearMask(); self.isMaskBrushActive = false }
                self.finish(token)
                session?.recordImageStudioTurn(prompt: text, version: version, elapsedSeconds: result.elapsedSeconds, note: result.textNote)
            } catch {
                guard let self, self.jobToken == token else { return }
                self.fail(error, provider: model.provider, token: token)
            }
        }
        activeTask = task
        return task
    }

    /// Stops the running job. The selected version stays as it was.
    public func cancel() {
        guard isGenerating || activeTask != nil else { return }
        activeTask?.cancel()
        activeTask = nil
        jobToken &+= 1
        isGenerating = false
        progressMessage = nil
    }

    private func finish(_ token: Int) {
        guard jobToken == token else { return }
        isGenerating = false
        progressMessage = nil
        activeTask = nil
    }

    private func fail(_ error: Error, provider: MiniBoxImageProvider, token: Int) {
        finish(token)
        if error is CancellationError || (error as? MiniBoxImageGenerationError) == .cancelled
            || (error as? URLError)?.code == .cancelled {
            lastError = nil
            return
        }
        switch error as? MiniBoxImageGenerationError {
        case .missingCredentials(let missing), .invalidCredentials(let missing):
            providerNeedingKey = missing
        default:
            providerNeedingKey = nil
        }
        lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    public func dismissError() {
        lastError = nil
        providerNeedingKey = nil
    }

    // MARK: Output

    @discardableResult
    public func copyCurrentToClipboard() -> Bool {
        guard let version = selectedVersion, let image = NSImage(data: version.imageData) else { return false }
        pasteboard.clearContents()
        let ok = pasteboard.writeObjects([image])
        if ok, NSApp != nil {
            ToastHUD.shared.show(title: "Imagem copiada", subtitle: version.label, symbolName: "doc.on.clipboard.fill",
                                 accent: MiniBoxTheme.signalGreen)
        }
        return ok
    }

    /// Writes the selected version as PNG in Pictures/MiniBox/Estudio and returns the file.
    @discardableResult
    public func saveCurrentPNG() -> URL? {
        guard let version = selectedVersion else { return nil }
        let data: Data
        if MiniBoxImageGenerationEngine.detectImageMimeType(version.imageData) == "image/png" {
            data = version.imageData
        } else if let source = CGImageSourceCreateWithData(version.imageData as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil), let png = Self.pngData(from: image) {
            data = png
        } else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "Estudio \(formatter.string(from: version.createdAt)) \(version.label).png"
        do {
            try FileManager.default.createDirectory(at: saveFolder, withIntermediateDirectories: true)
            let url = saveFolder.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            if NSApp != nil {
                ToastHUD.shared.show(title: "PNG salvo", subtitle: url.lastPathComponent, symbolName: "square.and.arrow.down.fill",
                                     accent: MiniBoxTheme.signalGreen)
            }
            return url
        } catch {
            lastError = "Não consegui salvar: \(error.localizedDescription)"
            return nil
        }
    }

    private func entity(title: String) -> MiniBoxEntity? {
        guard let version = selectedVersion else { return nil }
        let size = Self.pixelSize(of: version.imageData) ?? .zero
        return MiniBoxEntity.image(pngData: version.imageData, pixelWidth: Int(size.width), pixelHeight: Int(size.height),
                                   title: title, sourceAppID: "prism", sourceName: "Estúdio de Imagem")
    }

    /// Pins the selected version on screen through SnapShot's action. Falls back to saving a PNG.
    @discardableResult
    public func pinCurrentToScreen() -> Bool {
        guard let entity = entity(title: selectedVersion?.label ?? "Estúdio") else { return false }
        if MiniBoxHandoff.shared.dispatch(entity: entity, toActionID: Self.pinActionID) { return true }
        return saveCurrentPNG() != nil
    }

    /// The SnapShot action id that pins an image entity on screen.
    public static let pinActionID = "snapshot.pin"

    @discardableResult
    public func sendCurrentToRadar() -> Bool {
        guard let version = selectedVersion,
              let entity = entity(title: "Estúdio de Imagem: \(version.label)") else { return false }
        let ok = MiniBoxHandoff.shared.broadcastToTicker(entity)
        if NSApp != nil {
            ToastHUD.shared.show(title: ok ? "No Radar" : "O Radar está desligado", subtitle: ok ? version.label : "Ligue em Ajustes",
                                 symbolName: ok ? "dot.radiowaves.left.and.right" : "exclamationmark.triangle.fill",
                                 accent: ok ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
        }
        return ok
    }
}

private func min(_ a: MiniBoxImageResolution, _ b: MiniBoxImageResolution) -> MiniBoxImageResolution {
    let order: [MiniBoxImageResolution] = [.standard1K, .hd2K, .ultra4K]
    return (order.firstIndex(of: a) ?? 0) <= (order.firstIndex(of: b) ?? 0) ? a : b
}

// MARK: - Palette

/// Pure OLED darkroom with dark glass. Text colors pass WCAG 4.5:1 on `oled` and on `glass`.
enum Darkroom {
    static let oledSRGB = MiniBoxTheme.SRGB(r: 5 / 255, g: 5 / 255, b: 7 / 255)       // #050507
    static let glassSRGB = MiniBoxTheme.SRGB(r: 16 / 255, g: 17 / 255, b: 22 / 255)   // #101116
    static let inkSRGB = MiniBoxTheme.SRGB(r: 0.93, g: 0.945, b: 0.97)
    static let mutedSRGB = MiniBoxTheme.SRGB(r: 0.714, g: 0.745, b: 0.796)
    static let faintSRGB = MiniBoxTheme.SRGB(r: 0.604, g: 0.639, b: 0.698)
    static let createInkSRGB = MiniBoxTheme.SRGB(r: 5 / 255, g: 5 / 255, b: 7 / 255)
    static let createFillSRGB = MiniBoxTheme.SRGB(r: 0.97, g: 0.97, b: 0.98)

    static let oled = oledSRGB.color
    static let glass = glassSRGB.color
    static let ink = inkSRGB.color
    static let muted = mutedSRGB.color
    static let faint = faintSRGB.color
    static let createInk = createInkSRGB.color
    static let createFill = createFillSRGB.color
    static let line = Color.white.opacity(0.08)
    static let ghost = Color.white.opacity(0.055)
    static let ghostHover = Color.white.opacity(0.10)
    static let violet = prismAccent
    static let coral = Color(red: 1, green: 0.46, blue: 0.42)
    static let green = MiniBoxTheme.signalGreen
    static let amber = MiniBoxTheme.signalAmber

    /// The razor top rim of dark glass: light on top, gone at the bottom.
    static var rim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)
    }
}

/// Dark glass: a darkroom fill, a soft shadow and the specular rim.
private struct DarkGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var opacity: Double = 0.88

    func body(content: Content) -> some View {
        content
            .background(shape.fill(Darkroom.glass.opacity(opacity)))
            .background(shape.fill(.ultraThinMaterial).opacity(0.35))
            .overlay(shape.strokeBorder(Darkroom.rim, lineWidth: 0.75))
            .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
    }
}

private extension View {
    func darkGlass<S: InsettableShape>(_ shape: S, opacity: Double = 0.88) -> some View {
        modifier(DarkGlass(shape: shape, opacity: opacity))
    }
}

// MARK: - Spatial layout

/// Where the hero picture and the branch artboards sit on the canvas. Pure, so it is tested without a window.
struct ImageStudioSpatialLayout: Equatable {
    var hero: CGRect
    var branches: [CGRect]

    /// Space for the comparison label, image controls, composer and dial.
    static let insets = (top: CGFloat(62), bottom: CGFloat(126), leading: CGFloat(28))

    /// Branches show only when the canvas has room for them next to the hero.
    static let minimumBranchWidth: CGFloat = 1040

    /// Leave a gutter between the image and the open dial, including its labels.
    static func dialReserve(_ width: CGFloat) -> CGFloat {
        ImageStudioCinemaDial.diameter(for: width) + ImageStudioCinemaDial.labelWidth + 28
    }

    static func make(canvas: CGSize, heroAspect: CGFloat, branchAspects: [CGFloat]) -> ImageStudioSpatialLayout {
        let reserve = dialReserve(canvas.width)
        let rightEdge = canvas.width - reserve
        let spaced = CGRect(x: insets.leading, y: insets.top, width: max(1, rightEdge - insets.leading),
                            height: max(1, canvas.height - insets.top - insets.bottom))
        let aspect = heroAspect.isFinite && heroAspect > 0 ? heroAspect : 1.6
        guard !branchAspects.isEmpty, canvas.width >= minimumBranchWidth else {
            var hero = fit(aspect, in: spaced)
            hero.origin.x = min((canvas.width - hero.width) / 2, rightEdge - hero.width)
            return ImageStudioSpatialLayout(hero: hero, branches: [])
        }
        let heroBox = CGRect(x: spaced.minX, y: spaced.minY, width: (spaced.width * 0.68).rounded(), height: spaced.height)
        let hero = fit(aspect, in: heroBox.insetBy(dx: 12, dy: 18))
        let lane = CGRect(x: heroBox.maxX + 56, y: spaced.minY, width: max(1, spaced.maxX - heroBox.maxX - 56), height: spaced.height)
        let count = CGFloat(branchAspects.count)
        let width = min(300, lane.width * 0.86)
        let step = count > 1 ? min(lane.height * 0.30, (lane.height - width / 1.6) / (count - 1)) : 0
        let total = step * (count - 1) + width / max(0.5, branchAspects.last ?? 1.6)
        let startY = lane.midY - total / 2
        let branches = branchAspects.enumerated().map { index, raw -> CGRect in
            let ratio = raw.isFinite && raw > 0 ? raw : 1.6
            let height = min(width / ratio, lane.height * 0.46)
            let w = height * ratio
            let x = lane.minX + CGFloat(index) * min(36, (lane.width - w) / max(1, count))
            return CGRect(x: x.rounded(), y: (startY + step * CGFloat(index)).rounded(), width: w.rounded(), height: height.rounded())
        }
        return ImageStudioSpatialLayout(hero: hero, branches: branches)
    }

    static func fit(_ aspect: CGFloat, in box: CGRect) -> CGRect {
        var width = box.width, height = width / aspect
        if height > box.height { height = box.height; width = height * aspect }
        return CGRect(x: (box.midX - width / 2).rounded(), y: (box.midY - height / 2).rounded(), width: width.rounded(), height: height.rounded())
    }

    /// The hairline from the right edge of the hero to the left edge of a branch: a cubic curve.
    static func thread(from hero: CGRect, to branch: CGRect) -> Path {
        let start = CGPoint(x: hero.maxX, y: hero.midY)
        let end = CGPoint(x: branch.minX, y: branch.midY)
        let pull = max(40, (end.x - start.x) * 0.55)
        var path = Path()
        path.move(to: start)
        path.addCurve(to: end, control1: CGPoint(x: start.x + pull, y: start.y), control2: CGPoint(x: end.x - pull, y: end.y))
        return path
    }
}

// MARK: - View

/// The Image Studio as a spatial darkroom: the hero picture floats in OLED black with its branches, a 2×2 contact sheet,
/// a cinema dial and one director capsule. The conversation slides in as a glass drawer only when asked.
struct ChatImageStudioView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var state: ChatImageStudioState
    let session: PrismCardSession?
    var drawer: AnyView? = nil
    var onClose: () -> Void = {}
    var onOpenChat: () -> Void = {}
    var onAskChat: (String, String) -> Void = { _, _ in }
    var onConfigure: () -> Void = { MiniBoxImageStudioBus.openImageSettings() }

    @State private var voice = MiniBoxVoiceDictationController()
    @State private var showsPresets = false
    @State private var showsRatios = false
    @FocusState private var promptFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let drawerWidth = state.isChatDrawerOpen && drawer != nil ? min(440, max(340, (proxy.size.width * 0.32).rounded())) : 0
            let canvas = CGSize(width: proxy.size.width - drawerWidth, height: proxy.size.height)
            HStack(spacing: 0) {
                ZStack {
                    if drawer != nil {
                        RadialGradient(colors: [Darkroom.violet.opacity(0.065), Darkroom.oled],
                                       center: .center, startRadius: 0, endRadius: max(canvas.width, canvas.height) * 0.56)
                    }
                    if state.selectedVersion == nil {
                        createStage.padding(.trailing, canvas.width >= 760 ? 120 : 0)
                    } else {
                        ImageStudioSpatialStage(state: state, canvas: canvas, embedded: drawer == nil, onConfigure: onConfigure)
                    }
                    overlays(canvas)
                }
                .frame(width: canvas.width, height: canvas.height)
                .clipped()
                if drawerWidth > 0, let drawer {
                    drawerPanel(drawer).frame(width: drawerWidth).transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .background(Darkroom.oled)
        .preferredColorScheme(.dark)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: state.isChatDrawerOpen)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: state.isGenerating)
        .onAppear {
            state.refreshImageAccount()
            voice.onTranscript = { [state] text, _ in state.prompt = text }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in state.refreshImageAccount() }
        .onDisappear { voice.stopListening(commitFinal: false) }
    }

    private func overlays(_ canvas: CGSize) -> some View {
        ZStack {
            if state.selectedVersion == nil, canvas.width >= 760 {
                HStack {
                    Spacer(minLength: 0)
                    ImageStudioCinemaDial(state: state, diameter: ImageStudioCinemaDial.diameter(for: canvas.width), onConfigure: onConfigure)
                }
                .padding(.trailing, 16)
                .padding(.bottom, ImageStudioSpatialLayout.insets.bottom - ImageStudioSpatialLayout.insets.top)
            }

            VStack {
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 0) {
                    if canvas.width >= 760, state.selectedVersion != nil {
                        ImageStudioContactSheet(state: state).padding(.leading, 16)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 16)
            }

            VStack(spacing: 10) {
                Spacer(minLength: 0)
                if state.isGenerating { progressPill.transition(.opacity.combined(with: .move(edge: .bottom))) }
                else if let error = state.lastError { errorPill(error).transition(.opacity) }
                if state.isMaskBrushActive { brushRow.transition(.opacity.combined(with: .move(edge: .bottom))) }
                if showsPresets { presetRow.transition(.opacity.combined(with: .move(edge: .bottom))) }
                capsule
                    .padding(.leading, canvas.width >= 760 && state.selectedVersion != nil ? 248 : 18)
                    .padding(.trailing, 18)
            }
            .padding(.bottom, 18)
        }
    }

    // MARK: Empty stage

    private var createStage: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.badge.plus")
                .font(.system(size: 40, weight: .light)).foregroundStyle(Darkroom.violet)
                .shadow(color: Darkroom.violet.opacity(0.48), radius: 24)
            Text("Crie uma imagem").font(.system(size: 26, weight: .medium)).foregroundStyle(Darkroom.ink)
            Text(drawer == nil ? "Descreva sua ideia abaixo ou solte uma imagem aqui." : "Descreva sua ideia abaixo ou comece com uma foto.")
                .font(.system(size: 14)).foregroundStyle(Darkroom.muted)
            HStack(spacing: 10) {
                Button { Task { await state.openLatestCapture() } } label: {
                    Label("Última captura", systemImage: "viewfinder").padding(.horizontal, 14).frame(height: 36)
                        .darkGlass(Capsule())
                }
                Button {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.image]
                    panel.canChooseDirectories = false
                    if panel.runModal() == .OK, let url = panel.url { state.openImage(at: url) }
                } label: {
                    Label("Escolher imagem", systemImage: "folder").padding(.horizontal, 14).frame(height: 36)
                        .darkGlass(Capsule())
                }
            }
            .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(Darkroom.ink)
            .padding(.top, 10).disabled(state.isGenerating)
        }
        .multilineTextAlignment(.center)
        .padding(.bottom, 44)
        .onAppear { promptFocused = true }
    }

    // MARK: Director capsule

    private var canSend: Bool { !state.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !state.isGenerating }

    private var capsule: some View {
        HStack(spacing: 8) {
            StudioGhostPill("bubble.left.and.text.bubble.right", title: drawer == nil ? nil : "Chat / HTML",
                            help: "Abrir Chat / HTML", isOn: drawer != nil && state.isChatDrawerOpen) {
                if drawer == nil { onOpenChat() } else { state.isChatDrawerOpen.toggle() }
            }
            if drawer != nil { StudioGhostPill("xmark", help: "Fechar o Estúdio", action: onClose) }
            voiceButton
            TextField("", text: $state.prompt, prompt: Text(promptPlaceholder).foregroundColor(Darkroom.faint))
                .accessibilityLabel("Pedido para o Estúdio")
                .textFieldStyle(.plain).font(metrics.font(12)).foregroundStyle(Darkroom.ink)
                .focused($promptFocused)
                .onSubmit(send)
                .padding(.horizontal, 12).frame(height: 34)
                .background(Darkroom.oled.opacity(0.66), in: Capsule())
                .overlay(Capsule().strokeBorder(promptFocused ? Darkroom.violet.opacity(0.5) : Darkroom.line, lineWidth: 0.75))
            if state.selectedVersion != nil {
                CapsuleIconButton(symbol: state.isMaskBrushActive ? "paintbrush.pointed.fill" : "paintbrush.pointed",
                                  help: "Máscara: pintar a área que a IA pode mudar", color: Darkroom.coral, isOn: state.isMaskBrushActive) {
                    state.isMaskBrushActive.toggle()
                }
            }
            ratioPill
            CapsuleIconButton(symbol: "sparkles", help: "Atalhos criativos", color: Darkroom.violet, isOn: showsPresets) {
                showsPresets.toggle()
            }
            Button("Criar", action: send)
                .buttonStyle(CreatePillStyle())
                .disabled(!canSend)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Criar com \(ImageStudioCatalog.dialName(state.selectedModel)) (⌘↩)")
        }
        .padding(.horizontal, 8).frame(height: 50)
        .darkGlass(Capsule(), opacity: 0.9)
    }

    private struct CreatePillStyle: ButtonStyle {
        @Environment(\.miniboxScale) private var metrics
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(metrics.font(12, weight: .semibold))
                .foregroundStyle(Darkroom.createInk.opacity(isEnabled ? 1 : 0.74))
                .padding(.horizontal, 16).frame(height: 34)
                .background(Darkroom.createFill.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
                .shadow(color: .white.opacity(isEnabled ? 0.18 : 0), radius: 8)
        }
    }

    private var voiceButton: some View {
        let listening = voice.state.isListening
        return Button { voice.toggleListening() } label: {
            ZStack {
                if listening {
                    PrismVoiceWaveform(level: voice.audioLevel, isListening: true).frame(width: 26, height: 18)
                } else {
                    Image(systemName: "waveform").font(.system(size: 13, weight: .semibold)).foregroundStyle(Darkroom.violet)
                }
            }
            .frame(width: 34, height: 34)
            .background(Circle().fill(listening ? Darkroom.violet.opacity(0.22) : Darkroom.ghost))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(listening ? "Parar o ditado" : voice.state.errorMessage ?? "Ditar o pedido por voz")
        .accessibilityLabel("Voz")
    }

    private var ratioPill: some View {
        Button { showsRatios.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: "aspectratio").font(.system(size: 10.5, weight: .semibold))
                Text(ImageStudioCatalog.ratioLabel(state.aspectRatio)).font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
            }
            .foregroundStyle(Darkroom.muted)
            .padding(.horizontal, 10).frame(height: 34)
            .background(Darkroom.ghost, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Proporção")
        .accessibilityLabel("Proporção \(ImageStudioCatalog.ratioLabel(state.aspectRatio))")
        .popover(isPresented: $showsRatios, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(ImageStudioCatalog.aspectRatios) { ratio in
                    DialOption(title: ImageStudioCatalog.ratioLabel(ratio), isOn: ratio == state.aspectRatio) {
                        state.aspectRatio = ratio
                        showsRatios = false
                    }
                }
                Divider().padding(.vertical, 4)
                Text("Resolução").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Darkroom.faint).padding(.horizontal, 8)
                HStack(spacing: 4) {
                    ForEach(MiniBoxImageResolution.allCases) { res in
                        let allowed = res != .ultra4K || state.selectedModel.maxResolution == .ultra4K
                        DialOption(title: res.label, isOn: res == state.resolution) { state.resolution = res }
                            .disabled(!allowed).opacity(allowed ? 1 : 0.45)
                    }
                }
            }
            .padding(8).frame(width: 190).background(Darkroom.glass)
        }
    }

    private var presetRow: some View {
        HStack(spacing: 6) {
            ForEach(ImageStudioPreset.all.filter { $0.id != "light" }) { preset in
                StudioPresetChip(preset: preset, isDisabled: state.isGenerating) {
                    showsPresets = false
                    runPreset(preset)
                }
            }
        }
        .padding(6)
        .darkGlass(Capsule(), opacity: 0.86)
    }

    private var brushRow: some View {
        HStack(spacing: 10) {
            Circle().fill(Darkroom.coral).frame(width: 7, height: 7).shadow(color: Darkroom.coral, radius: 4)
            Text("Pincel").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Darkroom.muted)
            Slider(value: $state.maskBrushRadius, in: 6...90).frame(width: 140).controlSize(.mini).tint(Darkroom.coral)
                .accessibilityLabel("Tamanho do pincel")
            Button("Limpar") { state.clearMask() }
                .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Darkroom.ink)
                .disabled(!state.hasMask).opacity(state.hasMask ? 1 : 0.5)
        }
        .padding(.horizontal, 14).frame(height: 34)
        .darkGlass(Capsule(), opacity: 0.86)
    }

    private var promptPlaceholder: String {
        if state.selectedVersion == nil { return "Descreva a imagem que você quer criar…" }
        if state.hasMask { return "Diga o que muda na área pintada" }
        if state.isMaskBrushActive { return "Pinte a área e diga o que muda" }
        return "Descreva a edição…"
    }

    private func send() {
        guard canSend else { return }
        if voice.state.isListening { voice.stopListening(commitFinal: false) }
        state.generateOrEdit(prompt: state.prompt, session: session)
    }

    private func runPreset(_ preset: ImageStudioPreset) {
        switch preset.target {
        case .image: state.generateOrEdit(prompt: preset.prompt, session: session)
        case .chatHTML:
            state.isChatDrawerOpen = drawer != nil
            onAskChat(preset.prompt, preset.title)
        }
    }

    // MARK: Progress & errors

    private var progressPill: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small).tint(Darkroom.violet)
            Text(state.progressMessage ?? "Gerando…").font(.system(size: 12, weight: .medium)).foregroundStyle(Darkroom.ink).lineLimit(1)
            Text(ImageStudioCatalog.dialName(state.selectedModel)).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Darkroom.faint)
            Button("Cancelar") { state.cancel() }
                .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Darkroom.ink)
                .padding(.horizontal, 9).frame(height: 24)
                .background(Color.white.opacity(0.08), in: Capsule())
                .keyboardShortcut(.cancelAction)
        }
        .padding(.leading, 14).padding(.trailing, 6).frame(height: 36)
        .darkGlass(Capsule(), opacity: 0.94)
    }

    private func errorPill(_ message: String) -> some View {
        let destructive = MiniBoxTheme.actionToken(for: .destructive)
        return HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Darkroom.amber)
            Text(message).font(.system(size: 12)).foregroundStyle(Darkroom.ink).lineLimit(2)
            if state.providerNeedingKey != nil {
                Button("Conectar", action: onConfigure)
                    .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Darkroom.ink)
                    .padding(.horizontal, 9).frame(height: 24).background(Color.white.opacity(0.1), in: Capsule())
            }
            Button { state.dismissError() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(Darkroom.muted).help("Fechar o aviso")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: 560)
        .background(destructive.backgroundColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Darkroom.coral.opacity(0.3)))
    }

    // MARK: Chat / HTML drawer

    private func drawerPanel(_ content: AnyView) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Darkroom.violet)
                Text("Chat · HTML").font(.system(size: 12, weight: .semibold)).foregroundStyle(Darkroom.ink)
                Spacer()
                Button { state.isChatDrawerOpen = false } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 24, height: 24)
                }
                .buttonStyle(.plain).foregroundStyle(Darkroom.muted).help("Fechar a gaveta")
            }
            .padding(.horizontal, 14).frame(height: 40)
            Rectangle().fill(Darkroom.line).frame(height: 1)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Darkroom.glass.opacity(0.94))
        .background(.ultraThinMaterial)
        .overlay(alignment: .leading) { Rectangle().fill(Darkroom.rim).frame(width: 0.75) }
    }
}

// MARK: - Spatial stage

/// The hero picture with its halo, curtain and mask, and the branch artboards on hairline threads.
struct ImageStudioSpatialStage: View {
    @Bindable var state: ChatImageStudioState
    let canvas: CGSize
    let embedded: Bool
    var onConfigure: () -> Void
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        let selected = state.selectedVersion
        let image = selected.flatMap { NSImage(data: $0.imageData) }
        // Compare in the darkroom. Turning the curtain off brings back the branching artboards.
        let branches = embedded && state.isComparingBeforeAfter ? [] : state.branchVersions
        let branchImages = branches.map { NSImage(data: $0.imageData) }
        let layout = ImageStudioSpatialLayout.make(
            canvas: canvas,
            heroAspect: image.map(Self.aspect) ?? 1.6,
            branchAspects: branchImages.map { $0.map(Self.aspect) ?? 1.6 }
        )
        return ZStack(alignment: .topLeading) {
            if !embedded, let selected {
                // Ambient halo: the left and right colors of the picture, glowing softly behind it.
                let tones = Self.ambientTones(selected.imageData)
                ForEach(0..<2, id: \.self) { side in
                    // The gradient reaches zero inside its square, so no edge shows; the scale makes it an ellipse.
                    Rectangle()
                        .fill(RadialGradient(colors: [tones[side].opacity(0.46), tones[side].opacity(0.24), tones[side].opacity(0)],
                                             center: .center, startRadius: 0, endRadius: layout.hero.width * 0.54))
                        .frame(width: layout.hero.width * 1.1, height: layout.hero.width * 1.1)
                        .scaleEffect(x: 1, y: layout.hero.height * 1.65 / max(1, layout.hero.width))
                        .position(x: layout.hero.minX + layout.hero.width * (side == 0 ? 0.22 : 0.78), y: layout.hero.midY)
                        .allowsHitTesting(false)
                }
            }
            ForEach(Array(layout.branches.enumerated()), id: \.offset) { index, rect in
                ImageStudioSpatialLayout.thread(from: layout.hero, to: rect)
                    .stroke(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.16)], startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    .shadow(color: .white.opacity(0.25), radius: 2)
                    .allowsHitTesting(false)
                Circle().fill(Color.white.opacity(0.7)).frame(width: 4, height: 4)
                    .position(x: rect.minX, y: rect.midY).allowsHitTesting(false)
            }
            ForEach(Array(zip(branches.indices, branches)), id: \.1.id) { index, version in
                if index < layout.branches.count {
                    let rect = layout.branches[index]
                    BranchArtboard(version: version, image: branchImages[index], size: rect.size,
                                   onPromote: { state.select(version.id) },
                                   onCompare: {
                                       state.compareVersionID = version.id
                                       state.isComparingBeforeAfter = true
                                   })
                        .position(x: rect.midX, y: rect.midY)
                }
            }
            ImageStudioHero(state: state, image: image, size: layout.hero.size)
                .frame(width: layout.hero.width, height: layout.hero.height)
                .position(x: layout.hero.midX, y: layout.hero.midY)
            let diameter = ImageStudioCinemaDial.diameter(for: canvas.width)
            let dialWidth = diameter + ImageStudioCinemaDial.labelWidth
            let end = layout.branches.isEmpty ? layout.hero.maxX + 14 : canvas.width - dialWidth - 16
            ImageStudioCinemaDial(state: state, diameter: diameter, onConfigure: onConfigure)
                .frame(width: dialWidth, alignment: .leading)
                .position(x: end + dialWidth / 2, y: layout.hero.midY)
            imageControls
                .position(x: max(canvas.width >= 760 ? 428 : 170, layout.hero.midX), y: layout.hero.maxY + 29)
            if !layout.branches.isEmpty {
                Circle().fill(Color.white.opacity(0.85)).frame(width: 5, height: 5)
                    .shadow(color: .white, radius: 3)
                    .position(x: layout.hero.maxX, y: layout.hero.midY).allowsHitTesting(false)
            }
        }
        .frame(width: canvas.width, height: canvas.height)
    }

    private var imageControls: some View {
        HStack(spacing: 14) {
            zoomPill.padding(4).darkGlass(Capsule(), opacity: 0.74)
            HStack(spacing: 3) {
                StudioGhostPill("doc.on.doc", help: "Copiar a imagem") { state.copyCurrentToClipboard() }
                StudioGhostPill("square.and.arrow.down", help: "Salvar PNG") { state.saveCurrentPNG() }
                if let version = state.selectedVersion {
                    StudioGhostPill("rectangle.portrait.and.arrow.right", help: "Destacar imagem na mesa") {
                        version.showOnDesktop(scale: metrics)
                    }
                }
                StudioGhostPill("pin", help: "Fixar na tela") { state.pinCurrentToScreen() }
                StudioGhostPill("dot.radiowaves.left.and.right", help: "Mandar ao Radar") { state.sendCurrentToRadar() }
            }
            .padding(4).darkGlass(Capsule(), opacity: 0.74)
        }
        .fixedSize()
    }

    private var zoomPill: some View {
        HStack(spacing: 0) {
            Button { state.zoomOut() } label: { Image(systemName: "minus").frame(width: 28, height: 28) }
                .help("Diminuir")
            Button { state.zoomToFit() } label: {
                Text("\(Int((state.zoom * 100).rounded()))%").font(.system(size: 13, weight: .medium, design: .monospaced))
                    .frame(minWidth: 40, minHeight: 28)
            }
            .help("Ajustar à tela")
            Button { state.zoomIn() } label: { Image(systemName: "plus").frame(width: 28, height: 28) }
                .help("Aumentar")
        }
        .buttonStyle(.plain)
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(Darkroom.muted)
        .padding(.horizontal, 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zoom \(Int((state.zoom * 100).rounded()))%")
    }

    /// The average color of the left and right halves of a picture, a little brighter, for the halo.
    static func ambientTones(_ data: Data) -> [Color] {
        if let cached = toneCache.object(forKey: data as NSData) as? [NSColor] { return cached.map(Color.init(nsColor:)) }
        var pixels = [UInt8](repeating: 0, count: 8)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                         kCGImageSourceThumbnailMaxPixelSize: 64] as CFDictionary),
              let context = CGContext(data: &pixels, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 8,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return [Darkroom.violet, Darkroom.violet] }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 2, height: 1))
        let colors = (0..<2).map { index -> NSColor in
            let base = NSColor(red: CGFloat(pixels[index * 4]) / 255, green: CGFloat(pixels[index * 4 + 1]) / 255,
                               blue: CGFloat(pixels[index * 4 + 2]) / 255, alpha: 1)
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
            base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
            return NSColor(hue: hue, saturation: min(1, saturation * 1.4 + 0.1), brightness: max(0.55, brightness), alpha: 1)
        }
        toneCache.setObject(colors as NSArray, forKey: data as NSData)
        return colors.map(Color.init(nsColor:))
    }

    nonisolated(unsafe) private static let toneCache = NSCache<NSData, NSArray>()

    static func aspect(_ image: NSImage) -> CGFloat {
        let size = ImageStudioStage.pixelSize(image)
        return size.height > 0 ? size.width / size.height : 1.6
    }
}

/// The hero picture: zoom, the before/after curtain and the glowing coral mask brush.
struct ImageStudioHero: View {
    @Bindable var state: ChatImageStudioState
    @State private var imageOriginX: CGFloat = 0
    let image: NSImage?
    let size: CGSize

    var body: some View {
        let shown = CGSize(width: size.width * state.zoom, height: size.height * state.zoom)
        ScrollView([.horizontal, .vertical], showsIndicators: state.zoom > 1) {
            ImageStudioStage(state: state, image: image, size: shown)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("studioHero")).minX } action: { imageOriginX = $0 }
                .frame(minWidth: size.width, minHeight: size.height)
        }
        .coordinateSpace(name: "studioHero")
        .scrollDisabled(state.zoom <= 1 || state.isMaskBrushActive)
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.7), radius: 30, y: 14)
        .overlay(alignment: .topLeading) { labels }
        .overlay(alignment: .top) {
            if state.canCompare {
                let x = state.isComparingBeforeAfter ? imageOriginX + shown.width * state.splitPosition : size.width / 2
                StudioGhostPill("rectangle.split.2x1", title: "Antes / Depois", help: "Comparar com a versão anterior",
                                isOn: state.isComparingBeforeAfter) { state.isComparingBeforeAfter.toggle() }
                    .darkGlass(Capsule())
                    .offset(x: max(40, min(size.width - 40, x)) - size.width / 2, y: -38)
            }
        }
    }

    @ViewBuilder private var labels: some View {
        if let version = state.selectedVersion {
            HStack {
                if state.isComparingBeforeAfter, let before = state.compareVersion {
                    tag(before.label)
                    Spacer(minLength: 8)
                    tag(Self.title(version, lens: state.lens))
                } else {
                    tag(version.isOriginal ? version.label : Self.title(version, lens: state.lens))
                    Spacer(minLength: 8)
                }
            }
            .padding(12)
            .allowsHitTesting(false)
        }
    }

    static func title(_ version: ImageStudioVersion, lens: ImageStudioLens) -> String {
        guard !version.isOriginal else { return version.label }
        let model = MiniBoxImageModel.catalog.first { $0.displayName == version.modelDisplayName }
        let name = model.map(ImageStudioCatalog.dialName) ?? version.modelDisplayName
        return lens == .auto ? "\(version.label) · \(name)" : "\(name) · \(lens.title)"
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(Darkroom.ink).lineLimit(1)
            .padding(.horizontal, 10).frame(height: 24)
            .background(Color.black.opacity(0.62), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
    }
}

/// The picture at its shown size, with the curtain and the mask. Points go to the state in 0...1 image space.
struct ImageStudioStage: View {
    @Bindable var state: ChatImageStudioState
    let image: NSImage?
    let size: CGSize
    @State private var isDraggingStroke = false

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).antialiased(true)
                    .frame(width: size.width, height: size.height)
                if state.isComparingBeforeAfter, let before = state.compareVersion.flatMap({ NSImage(data: $0.imageData) }) {
                    curtain(before: before)
                }
                maskOverlay
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.system(size: 28, weight: .light)).foregroundStyle(Darkroom.faint)
                    Text("Sem imagem").font(.system(size: 12)).foregroundStyle(Darkroom.muted)
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func curtain(before: NSImage) -> some View {
        let x = size.width * state.splitPosition
        return ZStack(alignment: .topLeading) {
            Image(nsImage: before).resizable().interpolation(.high)
                .frame(width: size.width, height: size.height)
                .mask(alignment: .leading) { Rectangle().frame(width: x) }
            // Luminous razor line.
            Rectangle().fill(Color.white.opacity(0.95)).frame(width: 1, height: size.height)
                .shadow(color: .white.opacity(0.9), radius: 4).shadow(color: Darkroom.violet.opacity(0.5), radius: 10)
                .offset(x: x - 0.5)
            // Circular glass handle.
            Circle().fill(.ultraThinMaterial)
                .overlay(Circle().fill(Color.white.opacity(0.14)))
                .overlay(Circle().strokeBorder(Darkroom.rim, lineWidth: 1))
                .overlay(Image(systemName: "arrow.left.and.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Darkroom.ink))
                .frame(width: 30, height: 30)
                .shadow(color: .black.opacity(0.45), radius: 6)
                .offset(x: x - 15, y: size.height / 2 - 15)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .allowsHitTesting(!state.isMaskBrushActive)
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            state.splitPosition = ChatImageStudioState.clampSplit(value.location.x / max(1, size.width))
        })
        .accessibilityElement()
        .accessibilityLabel("Antes e depois")
        .accessibilityValue("\(Int(state.splitPosition * 100))%")
        .accessibilityAdjustableAction { direction in
            state.splitPosition += direction == .increment ? 0.05 : -0.05
        }
    }

    private var maskOverlay: some View {
        let strokes = state.maskStrokes
        let radii = state.maskStrokeWidths
        return Canvas { context, canvasSize in
            // A soft coral glow under a brighter core, so the mask reads as light on the photo.
            var glow = context
            glow.addFilter(.blur(radius: 9))
            for pass in 0..<2 {
                let ctx = pass == 0 ? glow : context
                let color = pass == 0 ? Darkroom.coral.opacity(0.75) : Darkroom.coral.opacity(0.5)
                for (index, stroke) in strokes.enumerated() where !stroke.isEmpty {
                    let radius = max(1, (index < radii.count ? radii[index] : 0.02) * canvasSize.width)
                    let points = stroke.map { CGPoint(x: $0.x * canvasSize.width, y: $0.y * canvasSize.height) }
                    var path = Path()
                    if points.count == 1 {
                        path.addEllipse(in: CGRect(x: points[0].x - radius, y: points[0].y - radius, width: radius * 2, height: radius * 2))
                        ctx.fill(path, with: .color(color))
                    } else {
                        path.addLines(points)
                        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: radius * 2, lineCap: .round, lineJoin: .round))
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .blendMode(.screen)
        .allowsHitTesting(state.isMaskBrushActive)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            let point = CGPoint(x: value.location.x / max(1, size.width), y: value.location.y / max(1, size.height))
            if !isDraggingStroke {
                isDraggingStroke = true
                state.beginMaskStroke(at: point, imageWidth: size.width)
            } else {
                state.continueMaskStroke(to: point)
            }
        }.onEnded { _ in isDraggingStroke = false }, including: state.isMaskBrushActive ? .all : .none)
        .onContinuousHover { phase in
            guard state.isMaskBrushActive else { return }
            switch phase {
            case .active: NSCursor.crosshair.set()
            case .ended: NSCursor.arrow.set()
            }
        }
    }

    static func pixelSize(_ image: NSImage) -> CGSize {
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return image.size
    }

    static func fit(_ size: CGSize, in box: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return box }
        let scale = min(box.width / size.width, box.height / size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }
}

/// One branched generation floating beside the hero. A click promotes it to the centre.
private extension ImageStudioVersion {
    @MainActor func showOnDesktop(scale: MiniBoxScaleMetrics) {
        guard let image = NSImage(data: imageData) else { return }
        MiniBoxDesktopCard.show(id: id, key: "minibox.prism.imageFrame", title: label + " · " + modelDisplayName, scale: scale) {
            Image(nsImage: image).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

private struct BranchArtboard: View {
    @Environment(\.miniboxScale) private var metrics
    let version: ImageStudioVersion
    let image: NSImage?
    let size: CGSize
    let onPromote: () -> Void
    let onCompare: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onPromote) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Darkroom.glass)
                if let image { Image(nsImage: image).resizable().interpolation(.medium).scaledToFill() }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isHovering ? Color.white.opacity(0.5) : Color.white.opacity(0.14), lineWidth: 0.75))
            .shadow(color: .black.opacity(0.6), radius: 20, y: 10)
            .overlay(alignment: .topLeading) {
                Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(Darkroom.ink).lineLimit(1)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Color.black.opacity(0.66), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
                    .offset(x: 8, y: -10)
            }
            .scaleEffect(isHovering ? 1.025 : 1)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: isHovering)
        .overlay(alignment: .topTrailing) {
            StudioGhostPill("rectangle.portrait.and.arrow.right", help: "Destacar versão na mesa") {
                version.showOnDesktop(scale: metrics)
            }.darkGlass(Circle()).padding(5)
        }
        .help("\(name): clique para trazer ao centro e ramificar dali")
        .accessibilityLabel("Ramo \(name)")
        .contextMenu {
            Button("Trazer ao centro", action: onPromote)
            Button("Comparar com o centro", action: onCompare)
        }
    }

    private var name: String {
        guard !version.isOriginal else { return version.label }
        return MiniBoxImageModel.catalog.first { $0.displayName == version.modelDisplayName }.map(ImageStudioCatalog.dialName)
            ?? version.modelDisplayName
    }
}

// MARK: - Contact sheet

/// The 2×2 contact sheet of the original and the newest edits, for one-click switching.
struct ImageStudioContactSheet: View {
    @Bindable var state: ChatImageStudioState
    static let thumb = CGSize(width: 96, height: 62)

    var body: some View {
        let items = state.contactSheetVersions
        let column = GridItem(.fixed(Self.thumb.width), spacing: 6)
        LazyVGrid(columns: Array(repeating: column, count: min(items.count, 2)), spacing: 6) {
            ForEach(items) { version in
                ContactThumb(version: version, isSelected: version.id == state.selectedVersion?.id,
                             isCompare: state.isComparingBeforeAfter && version.id == state.compareVersion?.id) {
                    state.select(version.id)
                }
            }
        }
        .padding(8)
        .fixedSize()
        .darkGlass(RoundedRectangle(cornerRadius: 14, style: .continuous), opacity: 0.84)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Folha de contato")
    }
}

private struct ContactThumb: View {
    let version: ImageStudioVersion
    let isSelected: Bool
    let isCompare: Bool
    let action: () -> Void

    var body: some View {
        let image = NSImage(data: version.imageData)
        return Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Darkroom.glass)
                if let image { Image(nsImage: image).resizable().interpolation(.medium).scaledToFill() }
                Text(version.label).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Darkroom.ink)
                    .padding(.horizontal, 5).frame(height: 15)
                    .background(Color.black.opacity(0.66), in: Capsule())
                    .padding(4)
            }
            .frame(width: ImageStudioContactSheet.thumb.width, height: ImageStudioContactSheet.thumb.height)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(isSelected ? Color.white.opacity(0.95) : isCompare ? Color.white.opacity(0.4) : Color.white.opacity(0.08),
                              lineWidth: isSelected ? 2 : 0.75))
        }
        .buttonStyle(.plain)
        .help(version.prompt ?? version.modelDisplayName)
        .accessibilityLabel(version.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Cinema dial

/// The sculptural dark-glass dial on the right edge: Lente, Luz and Motor, each one click away.
struct ImageStudioCinemaDial: View {
    enum Segment: String, CaseIterable, Identifiable {
        case lens, light, engine
        var id: String { rawValue }
        var title: String {
            switch self {
            case .lens: "Lente"
            case .light: "Luz"
            case .engine: "Motor"
            }
        }
        /// Where the segment points on the dial, in degrees from 3 o'clock, clockwise.
        var angle: Double {
            switch self {
            case .lens: -46
            case .light: 0
            case .engine: 46
            }
        }
    }

    @Bindable var state: ChatImageStudioState
    let diameter: CGFloat
    var onConfigure: () -> Void
    @State private var isOpen = true
    @State private var picking: Segment?
    nonisolated static let labelWidth: CGFloat = 100

    nonisolated static func diameter(for width: CGFloat) -> CGFloat {
        min(132, max(108, (width * 0.175).rounded() - labelWidth - 28))
    }

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                if isOpen { ring.transition(.scale(scale: 0.6).combined(with: .opacity)) }
                knob
            }
            .frame(width: diameter, height: diameter)
            if isOpen {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Segment.allCases) { segment in
                        label(segment).frame(height: 46, alignment: .leading)
                    }
                }
                .frame(width: Self.labelWidth, alignment: .leading)
                .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: isOpen)
    }

    private var ring: some View {
        let radius = diameter / 2
        return ZStack {
            Circle().fill(RadialGradient(colors: [Color(white: 0.13), Color(white: 0.05)], center: .center, startRadius: 4, endRadius: radius))
                .overlay(Circle().fill(.ultraThinMaterial).opacity(0.25))
                .overlay(Circle().strokeBorder(Darkroom.rim, lineWidth: 0.75))
                .shadow(color: .black.opacity(0.65), radius: 22, y: 10)
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for tick in 0..<60 {
                    let angle = Double(tick) / 60 * 2 * .pi
                    let inner = radius - (tick % 5 == 0 ? 12 : 9)
                    var path = Path()
                    path.move(to: CGPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner))
                    path.addLine(to: CGPoint(x: center.x + cos(angle) * (radius - 6), y: center.y + sin(angle) * (radius - 6)))
                    context.stroke(path, with: .color(.white.opacity(tick % 5 == 0 ? 0.32 : 0.14)), lineWidth: 1)
                }
                for segment in Segment.allCases {
                    let angle = segment.angle * .pi / 180
                    let on = picking == segment
                    var arc = Path()
                    arc.addArc(center: center, radius: radius - 18, startAngle: .degrees(segment.angle - 14), endAngle: .degrees(segment.angle + 14),
                               clockwise: false)
                    context.stroke(arc, with: .color(.white.opacity(on ? 0.75 : 0.28)), style: StrokeStyle(lineWidth: on ? 2.5 : 1.5, lineCap: .round))
                    var marker = Path()
                    marker.move(to: CGPoint(x: center.x + cos(angle) * (radius - 24), y: center.y + sin(angle) * (radius - 24)))
                    marker.addLine(to: CGPoint(x: center.x + cos(angle) * (radius - 4), y: center.y + sin(angle) * (radius - 4)))
                    context.stroke(marker, with: .color(.white.opacity(0.95)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    // Leader line from the rim to the label column.
                    var leader = Path()
                    let rim = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
                    let labelY = center.y + CGFloat(Segment.allCases.firstIndex(of: segment)! - 1) * size.height / 3
                    leader.move(to: rim)
                    leader.addLine(to: CGPoint(x: size.width + 8, y: labelY))
                    context.stroke(leader, with: .color(.white.opacity(0.3)), lineWidth: 0.75)
                }
            }
            .allowsHitTesting(false)
            // The three arcs are buttons too.
            ForEach(Segment.allCases) { segment in
                let angle = segment.angle * .pi / 180
                Button { picking = segment } label: { Circle().fill(Color.white.opacity(0.001)).frame(width: 34, height: 34) }
                    .buttonStyle(.plain)
                    .offset(x: cos(angle) * (radius - 18), y: sin(angle) * (radius - 18))
                    .help(segment.title)
                    .accessibilityLabel(segment.title)
            }
        }
    }

    private var knob: some View {
        Button { isOpen.toggle(); picking = nil } label: {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color(white: 0.20), Color(white: 0.07)], startPoint: .top, endPoint: .bottom))
                Circle().strokeBorder(Darkroom.rim, lineWidth: 0.75)
                Circle().fill(RadialGradient(colors: [Color(white: 0.11), Color(white: 0.04)], center: .center, startRadius: 1, endRadius: 22))
                    .padding(9)
                if !isOpen {
                    Image(systemName: "camera.aperture").font(.system(size: 15, weight: .medium)).foregroundStyle(Darkroom.muted)
                }
            }
            .frame(width: isOpen ? diameter * 0.47 : 46, height: isOpen ? diameter * 0.47 : 46)
            .shadow(color: .black.opacity(0.6), radius: 8, y: 4)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(isOpen ? "Recolher o dial de cinema" : "Abrir o dial de cinema: lente, luz e motor")
        .accessibilityLabel("Dial de cinema")
    }

    private func label(_ segment: Segment) -> some View {
        Button { picking = picking == segment ? nil : segment } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(segment.title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Darkroom.faint)
                HStack(spacing: 5) {
                    if segment == .engine {
                        Circle().fill(state.isConfigured(state.selectedModel.provider) ? Darkroom.green : Darkroom.amber).frame(width: 6, height: 6)
                    }
                    Text(value(segment)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Darkroom.ink)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(segment.title): \(value(segment))")
        .popover(isPresented: Binding(get: { picking == segment }, set: { if !$0, picking == segment { picking = nil } }),
                 arrowEdge: .leading) {
            options(segment)
        }
    }

    private func value(_ segment: Segment) -> String {
        switch segment {
        case .lens: state.lens.title
        case .light: state.light.title
        case .engine: ImageStudioCatalog.dialName(state.selectedModel)
        }
    }

    @ViewBuilder private func options(_ segment: Segment) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            switch segment {
            case .lens:
                ForEach(ImageStudioLens.allCases) { lens in
                    DialOption(title: lens.title, detail: lens.direction, isOn: state.lens == lens) { state.lens = lens; picking = nil }
                }
            case .light:
                ForEach(ImageStudioLight.allCases) { light in
                    DialOption(title: light.title, detail: light.direction, isOn: state.light == light) { state.light = light; picking = nil }
                }
            case .engine:
                ForEach(ImageStudioCatalog.dialModels) { model in
                    let ready = state.isConfigured(model.provider)
                    HStack(spacing: 6) {
                        Circle().fill(ready ? Darkroom.green : Darkroom.amber).frame(width: 6, height: 6)
                        DialOption(title: ImageStudioCatalog.dialName(model), isOn: state.selectedModelID == model.id) {
                            state.selectModel(model)
                            picking = nil
                        }
                        if !ready {
                            Button("Configurar") {
                                picking = nil
                                onConfigure()
                            }
                            .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(Darkroom.violet)
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(width: segment == .engine ? 280 : 250)
        .background(Darkroom.glass)
    }
}

private struct DialOption: View {
    let title: String
    var detail: String?
    let isOn: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).opacity(isOn ? 1 : 0)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: isOn ? .semibold : .medium)).foregroundStyle(Darkroom.ink)
                    if let detail { Text(detail).font(.system(size: 10.5)).foregroundStyle(Darkroom.faint).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Darkroom.ink)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(isHovering ? Color.white.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Small parts

/// A ghost pill of the floating header: no box until hover, a soft glass fill when on.
private struct StudioGhostPill: View {
    let symbol: String
    let title: String?
    let help: String
    var isOn = false
    let action: () -> Void
    @State private var isHovering = false

    init(_ symbol: String, title: String? = nil, help: String, isOn: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.help = help
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                if let title { Text(title).font(.system(size: 11.5, weight: .medium)).lineLimit(1) }
            }
            .fixedSize()
            .foregroundStyle(isOn || isHovering ? Darkroom.ink : Darkroom.muted)
            .padding(.horizontal, title == nil ? 0 : 10)
            .frame(minWidth: 32, minHeight: 32)
            .background(isOn ? Color.white.opacity(0.10) : isHovering ? Darkroom.ghostHover : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help).accessibilityLabel(title ?? help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .onHover { isHovering = $0 }
    }
}

private struct CapsuleIconButton: View {
    let symbol: String
    let help: String
    let color: Color
    var isOn = false
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isOn ? color : isHovering ? Darkroom.ink : Darkroom.muted)
                .frame(width: 34, height: 34)
                .background(Circle().fill(isOn ? color.opacity(0.2) : isHovering ? Darkroom.ghostHover : Darkroom.ghost))
                .overlay(Circle().strokeBorder(isOn ? color.opacity(0.55) : .clear, lineWidth: 0.75))
                .shadow(color: isOn ? color.opacity(0.5) : .clear, radius: 6)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .onHover { isHovering = $0 }
    }
}

private struct StudioPresetChip: View {
    let preset: ImageStudioPreset
    let isDisabled: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: preset.symbol).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(preset.target == .chatHTML ? Darkroom.green : Darkroom.violet)
                Text(preset.title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(isHovering ? Darkroom.ink : Darkroom.muted)
                    .lineLimit(1)
            }
            .fixedSize()
            .padding(.horizontal, 10).frame(height: 26)
            .background(Color.white.opacity(isHovering ? 0.09 : 0.04), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled).opacity(isDisabled ? 0.5 : 1)
        .help(preset.target == .chatHTML ? "Pede ao Chat uma página HTML ao vivo" : preset.prompt)
        .onHover { isHovering = $0 }
    }
}
