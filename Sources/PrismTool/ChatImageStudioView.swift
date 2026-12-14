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
    /// Nil for the original picture, which no engine made.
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

    static let aspectRatios: [MiniBoxImageAspectRatio] = [.auto, .square, .landscape16x9, .portrait9x16, .portrait3x4]

    static func ratioLabel(_ ratio: MiniBoxImageAspectRatio) -> String {
        ratio == .portrait3x4 ? "4:5" : ratio.label
    }
}

// MARK: - State

/// Everything the Image Studio knows: the versions, the selection, the mask, the engine and the job that runs.
@MainActor
@Observable
public final class ChatImageStudioState {
    public static let resolutionDefaultsKey = "minibox.prism.imageStudio.resolution"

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
        didSet { defaults.set(resolution.rawValue, forKey: Self.resolutionDefaultsKey) }
    }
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
        resolution = defaults.string(forKey: Self.resolutionDefaultsKey).flatMap(MiniBoxImageResolution.init(rawValue:)) ?? .standard1K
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
        parentID: UUID
    ) -> ImageStudioVersion {
        let version = ImageStudioVersion(
            imageData: imageData,
            label: "v\(versions.count)",
            prompt: prompt,
            modelDisplayName: model.displayName,
            provider: model.provider,
            parentVersionID: parentID
        )
        versions.append(version)
        selectedVersionID = version.id
        compareVersionID = parentID
        isComparingBeforeAfter = true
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
        guard let base = selectedVersion else { return nil }
        cancel()

        let model = selectedModel
        let mask: Data? = model.supportsMask && hasMask
            ? Self.pixelSize(of: base.imageData).flatMap { renderMaskPNGData(size: $0) }
            : nil
        let request = MiniBoxImageEditRequest(
            prompt: mask == nil ? text : text + "\nAltere só a área marcada na máscara (branco = editar, preto = manter).",
            model: model,
            aspectRatio: aspectRatio,
            resolution: model.maxResolution == .ultra4K ? resolution : min(resolution, model.maxResolution),
            sourceImageData: model.supportsEdit ? base.imageData : nil,
            sourceImageMimeType: model.supportsEdit ? MiniBoxImageGenerationEngine.detectImageMimeType(base.imageData) : nil,
            maskImageData: mask,
            maskImageMimeType: mask == nil ? nil : "image/png",
            referenceImages: model.supportsEdit ? [] : [MiniBoxImageReference(data: base.imageData,
                                                                              mimeType: MiniBoxImageGenerationEngine.detectImageMimeType(base.imageData))]
        )

        jobToken &+= 1
        let token = jobToken
        isGenerating = true
        lastError = nil
        providerNeedingKey = nil
        progressMessage = "Enviando para \(model.provider.shortName)…"
        prompt = ""
        let engine = self.engine
        let parentID = base.id

        let onProgress: @Sendable (MiniBoxImageProgress) -> Void = { [weak self] progress in
            Task { @MainActor in
                guard let self, self.jobToken == token, self.isGenerating else { return }
                self.progressMessage = progress.message
            }
        }
        let task = Task { @MainActor [weak self] in
            do {
                let result = try await engine.generateOrEdit(request, onProgress: onProgress)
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

private enum Darkroom {
    static let void = MiniBoxTheme.Obsidian.void            // #07080B
    static let canvas = MiniBoxTheme.Obsidian.canvas        // #0B0D12
    static let elevated = MiniBoxTheme.Obsidian.elevated    // #11141B
    static let raised = MiniBoxTheme.Obsidian.raised        // #191D26
    static let ink = MiniBoxTheme.Obsidian.ink
    static let muted = MiniBoxTheme.Obsidian.muted
    static let faint = MiniBoxTheme.Obsidian.faint
    static let line = Color.white.opacity(0.08)
    static let violet = prismAccent
    static let coral = Color(red: 1, green: 0.46, blue: 0.42)
    static let green = MiniBoxTheme.signalGreen
    static let amber = MiniBoxTheme.signalAmber
}

// MARK: - View

/// The full-window Image Studio: a dark canvas with versions on the left, the Veto conversation on the right.
struct ChatImageStudioView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var state: ChatImageStudioState
    let session: PrismCardSession?
    var onClose: () -> Void = {}
    var onAskChat: (String, String) -> Void = { _, _ in }
    var onConfigure: () -> Void = { MiniBoxImageStudioBus.openImageSettings() }

    @State private var showsEngineMenu = false
    @FocusState private var promptFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Rectangle().fill(Darkroom.line).frame(height: 1)
            engineStrip
            Rectangle().fill(Darkroom.line).frame(height: 1)
            ZStack {
                ImageStudioStage(state: state)
                VStack {
                    Spacer()
                    if state.isGenerating { progressPill.transition(.opacity.combined(with: .move(edge: .bottom))) }
                    else if let error = state.lastError { errorPill(error).transition(.opacity) }
                }
                .padding(.bottom, 14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Darkroom.void)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: state.isGenerating)
            Rectangle().fill(Darkroom.line).frame(height: 1)
            promptBar
            filmstrip
        }
        .background(Darkroom.void)
        .preferredColorScheme(.dark)
    }

    // MARK: Toolbar

    private var toolbar: some View {
        // Full labels when they fit; icons with tooltips in a narrow window.
        ViewThatFits(in: .horizontal) {
            toolbarRow(titled: true)
            toolbarRow(titled: false)
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .frame(maxWidth: .infinity)
        .background(Darkroom.canvas)
    }

    private func toolbarRow(titled: Bool) -> some View {
        HStack(spacing: 4) {
            HStack(spacing: 7) {
                Image(systemName: "wand.and.stars").font(.system(size: 12, weight: .semibold)).foregroundStyle(Darkroom.violet)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Estúdio de Imagem").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Darkroom.ink)
                    Text(state.sourceLabel).font(.system(size: 10.5)).foregroundStyle(Darkroom.faint).lineLimit(1)
                }
                .frame(maxWidth: 180, alignment: .leading)
            }
            .fixedSize()
            .padding(.trailing, 8)
            group {
                StudioGhostButton("minus.magnifyingglass", help: "Diminuir") { state.zoomOut() }
                Button { state.zoomToFit() } label: {
                    Text("\(Int((state.zoom * 100).rounded()))%")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Darkroom.muted).frame(minWidth: 40, minHeight: 26)
                }.buttonStyle(.plain).help("Tamanho atual")
                StudioGhostButton("plus.magnifyingglass", help: "Aumentar") { state.zoomIn() }
                StudioGhostButton("arrow.up.left.and.down.right.magnifyingglass", title: titled ? "Ajustar" : nil,
                                  help: "Ajustar à tela") { state.zoomToFit() }
            }
            group {
                StudioGhostButton("rectangle.split.2x1", title: titled ? "Antes / Depois" : nil, help: "Antes / Depois: comparar com a versão anterior",
                                  isOn: state.isComparingBeforeAfter, isDisabled: !state.canCompare) {
                    state.isComparingBeforeAfter.toggle()
                }
                StudioGhostButton("paintbrush.pointed", title: titled ? "Máscara" : nil, help: "Máscara: pintar a área que a IA pode mudar",
                                  color: Darkroom.coral, isOn: state.isMaskBrushActive) {
                    state.isMaskBrushActive.toggle()
                }
                if state.isMaskBrushActive {
                    Slider(value: $state.maskBrushRadius, in: 6...90).frame(width: 84).controlSize(.mini).tint(Darkroom.coral)
                        .help("Tamanho do pincel")
                    StudioGhostButton("eraser", title: titled ? "Limpar" : nil, help: "Limpar a máscara", isDisabled: !state.hasMask) {
                        state.clearMask()
                    }
                }
            }
            Spacer(minLength: 8)
            StudioGhostButton("doc.on.doc", help: "Copiar a imagem") { state.copyCurrentToClipboard() }
            StudioGhostButton("square.and.arrow.down", help: "Salvar PNG") { state.saveCurrentPNG() }
            StudioGhostButton("pin", help: "Fixar na tela") { state.pinCurrentToScreen() }
            StudioGhostButton("dot.radiowaves.left.and.right", help: "Mandar ao Radar") { state.sendCurrentToRadar() }
            Rectangle().fill(Darkroom.line).frame(width: 1, height: 18).padding(.horizontal, 4)
            StudioGhostButton("xmark", title: "Fechar Estúdio", help: "Fechar Estúdio e voltar só para a conversa", action: onClose)
        }
    }

    private func group(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 2) { content() }
            .padding(.horizontal, 3).frame(height: 32)
            .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Darkroom.line))
    }

    // MARK: Engine strip

    private var engineStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                engineButton
                Spacer(minLength: 4)
                chips("Proporção", ImageStudioCatalog.aspectRatios, selection: state.aspectRatio,
                      label: ImageStudioCatalog.ratioLabel) { state.aspectRatio = $0 }
                chips("Resolução", MiniBoxImageResolution.allCases, selection: state.resolution, label: \.label,
                      isEnabled: { $0 != .ultra4K || state.selectedModel.maxResolution == .ultra4K }) { state.resolution = $0 }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ImageStudioPreset.all) { preset in
                        StudioPresetChip(preset: preset, isDisabled: state.isGenerating) { runPreset(preset) }
                    }
                }
                .padding(.trailing, 28)
            }
            .mask {
                // The last chips fade out, so the row reads as scrollable rather than cut.
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 36)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Darkroom.elevated)
    }

    private var engineButton: some View {
        let model = state.selectedModel
        let ready = state.isConfigured(model.provider)
        return Button { showsEngineMenu.toggle() } label: {
            HStack(spacing: 8) {
                Circle().fill(ready ? Darkroom.green : Darkroom.amber).frame(width: 7, height: 7)
                Image(systemName: model.provider.symbolName).font(.system(size: 11, weight: .semibold)).foregroundStyle(Darkroom.violet)
                Text(model.provider.shortName).font(.system(size: 12, weight: .semibold)).foregroundStyle(Darkroom.ink)
                Text(ImageStudioCatalog.shortName(model)).font(.system(size: 12)).foregroundStyle(Darkroom.muted)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Darkroom.faint)
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(Darkroom.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Darkroom.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Motor de imagem")
        .popover(isPresented: $showsEngineMenu, arrowEdge: .bottom) {
            ImageStudioEngineMenu(state: state, onConfigure: {
                showsEngineMenu = false
                onConfigure()
            }, onPick: { showsEngineMenu = false })
        }
    }

    private func chips<T: Hashable>(
        _ title: String,
        _ items: [T],
        selection: T,
        label: @escaping (T) -> String,
        isEnabled: @escaping (T) -> Bool = { _ in true },
        pick: @escaping (T) -> Void
    ) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Darkroom.faint)
            HStack(spacing: 1) {
                ForEach(items, id: \.self) { item in
                    let on = item == selection
                    Button { pick(item) } label: {
                        Text(label(item))
                            .font(.system(size: 10.5, weight: on ? .semibold : .medium))
                            .foregroundStyle(on ? Darkroom.ink : Darkroom.muted)
                            .padding(.horizontal, 7).frame(height: 22)
                            .background(on ? Darkroom.raised : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(!isEnabled(item)).opacity(isEnabled(item) ? 1 : 0.4)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    // MARK: Prompt

    private var promptBar: some View {
        let canSend = !state.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !state.isGenerating
        let token = MiniBoxTheme.actionToken(for: .primary)
        return HStack(spacing: 10) {
            Image(systemName: state.hasMask ? "paintbrush.pointed.fill" : "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(state.hasMask ? Darkroom.coral : Darkroom.violet)
            TextField(promptPlaceholder, text: $state.prompt, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Darkroom.ink)
                .lineLimit(1...3).focused($promptFocused)
                .onSubmit(send)
            Button(action: send) {
                Label(state.selectedVersion?.isOriginal == false ? "Editar \(state.selectedVersion?.label ?? "")" : "Gerar",
                      systemImage: "arrow.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(token.foregroundColor)
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(token.backgroundColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(token.borderColor, lineWidth: 0.75))
            }
            .buttonStyle(.plain).disabled(!canSend).opacity(canSend ? 1 : 0.55)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Enviar ao motor de imagem (⌘↩)")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Darkroom.elevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(promptFocused ? Darkroom.violet.opacity(0.45) : Darkroom.line))
        .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 8)
        .background(Darkroom.canvas)
    }

    private var promptPlaceholder: String {
        if state.hasMask { return "Diga o que muda na área pintada" }
        if state.isMaskBrushActive { return "Pinte a área e diga o que muda" }
        return "Descreva a edição: troque o céu, deixe mais quente, remova o texto…"
    }

    private func send() {
        guard !state.isGenerating else { return }
        state.generateOrEdit(prompt: state.prompt, session: session)
    }

    private func runPreset(_ preset: ImageStudioPreset) {
        switch preset.target {
        case .image: state.generateOrEdit(prompt: preset.prompt, session: session)
        case .chatHTML: onAskChat(preset.prompt, preset.title)
        }
    }

    // MARK: Progress & errors

    private var progressPill: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small).tint(Darkroom.violet)
            Text(state.progressMessage ?? "Gerando…").font(.system(size: 12, weight: .medium)).foregroundStyle(Darkroom.ink)
                .lineLimit(1)
            Text(state.selectedModel.provider.shortName).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Darkroom.faint)
            Button("Cancelar") { state.cancel() }
                .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Darkroom.ink)
                .padding(.horizontal, 9).frame(height: 24)
                .background(Color.white.opacity(0.08), in: Capsule())
                .keyboardShortcut(.cancelAction)
        }
        .padding(.leading, 14).padding(.trailing, 6).frame(height: 36)
        .background(Darkroom.raised.opacity(0.96), in: Capsule())
        .overlay(Capsule().strokeBorder(Darkroom.violet.opacity(0.35)))
        .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
    }

    private func errorPill(_ message: String) -> some View {
        let destructive = MiniBoxTheme.actionToken(for: .destructive)
        return HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Darkroom.amber)
            Text(message).font(.system(size: 12)).foregroundStyle(Darkroom.ink).lineLimit(2)
            if state.providerNeedingKey != nil {
                Button("Configurar chave", action: onConfigure)
                    .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Darkroom.ink)
                    .padding(.horizontal, 9).frame(height: 24).background(Color.white.opacity(0.1), in: Capsule())
            }
            Button { state.dismissError() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(Darkroom.muted).help("Fechar o aviso")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: 560)
        .background(destructive.backgroundColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Darkroom.coral.opacity(0.3)))
    }

    // MARK: Filmstrip

    private var filmstrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(state.versions) { version in
                    ImageStudioThumb(version: version, isSelected: version.id == state.selectedVersion?.id,
                                     isCompare: state.isComparingBeforeAfter && version.id == state.compareVersion?.id) {
                        state.select(version.id)
                    }
                }
                if state.isGenerating {
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Darkroom.raised)
                            .overlay(ProgressView().controlSize(.small))
                            .frame(width: 84, height: 56)
                        Text("v\(state.versions.count)").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Darkroom.faint)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(height: 96)
        .background(Darkroom.canvas)
    }
}

// MARK: - Canvas stage

/// The picture, the before/after curtain and the mask brush. Points go to the state in 0...1 image space.
struct ImageStudioStage: View {
    @Bindable var state: ChatImageStudioState
    @State private var isDraggingStroke = false

    var body: some View {
        GeometryReader { proxy in
            let selected = state.selectedVersion
            let image = selected.flatMap { NSImage(data: $0.imageData) }
            let imageSize = image.map(Self.pixelSize) ?? CGSize(width: 16, height: 10)
            let fitted = Self.fit(imageSize, in: CGSize(width: max(1, proxy.size.width - 48), height: max(1, proxy.size.height - 48)))
            let shown = CGSize(width: fitted.width * state.zoom, height: fitted.height * state.zoom)
            ScrollView([.horizontal, .vertical], showsIndicators: state.zoom > 1) {
                ZStack {
                    if let image {
                        Image(nsImage: image).resizable().interpolation(.high).antialiased(true)
                            .frame(width: shown.width, height: shown.height)
                        if state.isComparingBeforeAfter, let before = state.compareVersion.flatMap({ NSImage(data: $0.imageData) }) {
                            curtain(before: before, size: shown)
                        }
                        maskOverlay(size: shown)
                    } else {
                        emptyStage
                    }
                }
                .frame(width: shown.width, height: shown.height)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .shadow(color: .black.opacity(0.6), radius: 24, y: 10)
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.white.opacity(0.06)))
                .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
            }
            .scrollDisabled(state.zoom <= 1 || state.isMaskBrushActive)
        }
        .overlay(alignment: .topLeading) { versionBadge }
    }

    @ViewBuilder private var versionBadge: some View {
        if let version = state.selectedVersion {
            HStack(spacing: 6) {
                if state.isComparingBeforeAfter, let before = state.compareVersion {
                    Text(before.label).foregroundStyle(Darkroom.muted)
                    Image(systemName: "arrow.right").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Darkroom.faint)
                }
                Text(version.label).foregroundStyle(Darkroom.ink)
                if let provider = version.provider {
                    Text(provider.shortName).foregroundStyle(Darkroom.faint)
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 10).frame(height: 24)
            .background(Darkroom.elevated.opacity(0.92), in: Capsule())
            .overlay(Capsule().strokeBorder(Darkroom.line))
            .padding(14)
        }
    }

    private var emptyStage: some View {
        VStack(spacing: 8) {
            Image(systemName: "photo").font(.system(size: 28, weight: .light)).foregroundStyle(Darkroom.faint)
            Text("Sem imagem").font(.system(size: 12)).foregroundStyle(Darkroom.muted)
        }
    }

    private func curtain(before: NSImage, size: CGSize) -> some View {
        let x = size.width * state.splitPosition
        return ZStack(alignment: .topLeading) {
            Image(nsImage: before).resizable().interpolation(.high)
                .frame(width: size.width, height: size.height)
                .mask(alignment: .leading) { Rectangle().frame(width: x) }
            Rectangle()
                .fill(LinearGradient(colors: [Darkroom.violet.opacity(0.0), Color.white.opacity(0.95), Darkroom.violet.opacity(0.0)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 2, height: size.height)
                .shadow(color: Darkroom.violet.opacity(0.9), radius: 6)
                .offset(x: x - 1)
            Circle()
                .fill(Darkroom.raised)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5))
                .overlay(Image(systemName: "arrow.left.and.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Darkroom.ink))
                .frame(width: 30, height: 30)
                .shadow(color: .black.opacity(0.5), radius: 6)
                .offset(x: x - 15, y: size.height / 2 - 15)
            HStack {
                curtainLabel(state.compareVersion?.label ?? "Antes")
                Spacer()
                curtainLabel(state.selectedVersion?.label ?? "Depois")
            }
            .padding(10)
            .frame(width: size.width)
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

    private func curtainLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Darkroom.ink)
            .padding(.horizontal, 8).frame(height: 20)
            .background(Color.black.opacity(0.62), in: Capsule())
    }

    @ViewBuilder private func maskOverlay(size: CGSize) -> some View {
        let strokes = state.maskStrokes
        let radii = state.maskStrokeWidths
        Canvas { context, canvasSize in
            for (index, stroke) in strokes.enumerated() where !stroke.isEmpty {
                let radius = max(1, (index < radii.count ? radii[index] : 0.02) * canvasSize.width)
                let points = stroke.map { CGPoint(x: $0.x * canvasSize.width, y: $0.y * canvasSize.height) }
                var path = Path()
                if points.count == 1 {
                    path.addEllipse(in: CGRect(x: points[0].x - radius, y: points[0].y - radius, width: radius * 2, height: radius * 2))
                    context.fill(path, with: .color(Darkroom.coral.opacity(0.42)))
                } else {
                    path.addLines(points)
                    context.stroke(path, with: .color(Darkroom.coral.opacity(0.42)),
                                   style: StrokeStyle(lineWidth: radius * 2, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .frame(width: size.width, height: size.height)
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

// MARK: - Engine menu

struct ImageStudioEngineMenu: View {
    @Bindable var state: ChatImageStudioState
    var onConfigure: () -> Void
    var onPick: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(MiniBoxImageProvider.allCases) { provider in
                let ready = state.isConfigured(provider)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        Circle().fill(ready ? Darkroom.green : Darkroom.amber).frame(width: 7, height: 7)
                        Text(provider.displayName).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Darkroom.ink)
                        Spacer(minLength: 8)
                        if !ready {
                            Button("Configurar", action: onConfigure)
                                .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(Darkroom.violet)
                        } else {
                            Text("Pronto").font(.system(size: 10.5)).foregroundStyle(Darkroom.faint)
                        }
                    }
                    FlowRow(spacing: 5) {
                        ForEach(MiniBoxImageModel.models(for: provider)) { model in
                            let on = model.id == state.selectedModelID
                            Button {
                                state.selectModel(model)
                                onPick()
                            } label: {
                                Text(ImageStudioCatalog.shortName(model))
                                    .font(.system(size: 11, weight: on ? .semibold : .medium))
                                    .foregroundStyle(on ? Darkroom.ink : Darkroom.muted)
                                    .padding(.horizontal, 9).frame(height: 24)
                                    .background(on ? Darkroom.violet.opacity(0.22) : Color.white.opacity(0.05),
                                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(on ? Darkroom.violet.opacity(0.55) : Darkroom.line))
                            }
                            .buttonStyle(.plain).help(model.summary)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 320)
        .background(Darkroom.elevated)
    }
}

/// A row that wraps its chips onto the next line.
private struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
        }
        return CGSize(width: width, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

// MARK: - Small parts

private struct StudioGhostButton: View {
    let symbol: String
    let title: String?
    let help: String
    var color: Color = Darkroom.violet
    var isOn = false
    var isDisabled = false
    let action: () -> Void
    @State private var isHovering = false

    init(_ symbol: String, title: String? = nil, help: String, color: Color = Darkroom.violet,
         isOn: Bool = false, isDisabled: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.help = help
        self.color = color
        self.isOn = isOn
        self.isDisabled = isDisabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                if let title { Text(title).font(.system(size: 11.5, weight: .medium)).lineLimit(1) }
            }
            .fixedSize()
            .foregroundStyle(isOn ? color : isHovering ? Darkroom.ink : Darkroom.muted)
            .padding(.horizontal, title == nil ? 0 : 8)
            .frame(minWidth: 26, minHeight: 26)
            .background(isOn ? color.opacity(0.16) : isHovering ? Color.white.opacity(0.07) : .clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled).opacity(isDisabled ? 0.4 : 1)
        .help(help).accessibilityLabel(title ?? help)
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
            }
            .padding(.horizontal, 10).frame(height: 26)
            .background(Color.white.opacity(isHovering ? 0.08 : 0.04), in: Capsule())
            .overlay(Capsule().strokeBorder(Darkroom.line))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled).opacity(isDisabled ? 0.5 : 1)
        .help(preset.target == .chatHTML ? "Pede ao Chat uma página HTML ao vivo" : preset.prompt)
        .onHover { isHovering = $0 }
    }
}

private struct ImageStudioThumb: View {
    let version: ImageStudioVersion
    let isSelected: Bool
    let isCompare: Bool
    let action: () -> Void

    var body: some View {
        let image = NSImage(data: version.imageData)
        return Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Darkroom.raised)
                    if let image { Image(nsImage: image).resizable().interpolation(.medium).scaledToFill() }
                }
                .frame(width: 84, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Darkroom.violet : isCompare ? Color.white.opacity(0.35) : Darkroom.line,
                                  lineWidth: isSelected ? 2 : 1))
                .shadow(color: isSelected ? Darkroom.violet.opacity(0.35) : .clear, radius: 8)
                HStack(spacing: 4) {
                    Text(version.label).font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isSelected ? Darkroom.ink : Darkroom.muted)
                    if let provider = version.provider {
                        Text(provider.shortName).font(.system(size: 9.5)).foregroundStyle(Darkroom.faint)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .help(version.prompt ?? version.modelDisplayName)
        .accessibilityLabel(version.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
