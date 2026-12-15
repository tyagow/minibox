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
        case "antigravity": "Antigravity"
        default: model.displayName
        }
    }

    static let aspectRatios: [MiniBoxImageAspectRatio] = [.auto, .square, .landscape16x9, .portrait9x16, .fourByFive]

    static func ratioLabel(_ ratio: MiniBoxImageAspectRatio) -> String { ratio.label }

    /// The engines of the cinema dial, in the order Tiago reaches for them.
    static let dialModelIDs = [
        "higgsfield/soul/v1.0/text-to-image", "gemini-3-pro-image-preview", "gemini-2.5-flash-image",
        "flux-pro", "recraft", "ideogram", "gpt-image-1.5", "antigravity"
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
        // Uses the owner's Antigravity account through agy: no key.
        case "antigravity": "Antigravity"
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

/// Everything the Image Studio knows: the versions, the selection, the mask, the engine and the job that runs,
/// and the library every version is written to.
@MainActor
@Observable
public final class ChatImageStudioState {
    /// The same key Settings uses, so both show one resolution.
    public static let resolutionDefaultsKey = MiniBoxImageProviderStore.resolutionDefaultsKey
    public static let sidebarWidthKey = "minibox.prism.studioSidebarWidth"
    public static let sidebarCollapsedKey = "minibox.prism.studioSidebarCollapsed"
    public static let chatDockWidthKey = "minibox.prism.studioChatWidth"
    public static let exportFormatKey = "minibox.prism.studioExportFormat"
    public static let exportScaleKey = "minibox.prism.studioExportScale"

    public internal(set) var versions: [ImageStudioVersion] = []
    /// Tools, selection, adjustments, layers and the undo stack of the pro Estúdio.
    public let pro = ImageStudioProState()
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

    // Crop: a rectangle in 0...1 image space while the crop is open, nil otherwise.
    public var cropRect: CGRect?
    public var cropAspect: ImageStudioCropAspect = .free
    public internal(set) var isApplyingEdit = false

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

    // Direction
    public var lens: ImageStudioLens = .auto
    public var light: ImageStudioLight = .natural
    /// The conversation's column on the right (W16Y: it pushes the picture, never covers it).
    public var isChatDrawerOpen = false
    /// Column or slim bar: the user's choice. `.auto` lets the width decide. Never saved: a new Estúdio starts on auto.
    public var chatDock: ImageStudioChatDockChoice = .auto
    /// The stored width of the chat column. The layout clamps it to the window.
    public var chatDockWidth: CGFloat {
        didSet {
            let clamped = min(ImageStudioCanvasLayout.chatMaxWidth, max(ImageStudioCanvasLayout.chatMinWidth,
                                                                        chatDockWidth.isFinite ? chatDockWidth : ImageStudioCanvasLayout.chatDefaultWidth)).rounded()
            if clamped != chatDockWidth { chatDockWidth = clamped }
            if oldValue != clamped { defaults.set(Double(clamped), forKey: Self.chatDockWidthKey) }
        }
    }
    public var prompt = ""
    public internal(set) var isGenerating = false
    public internal(set) var progressMessage: String?
    public internal(set) var lastError: String?
    /// The provider that needs a key after the last attempt, so the view can offer "Configurar chave".
    public internal(set) var providerNeedingKey: MiniBoxImageProvider?
    public private(set) var lastElapsedSeconds: Double?
    @ObservationIgnored public private(set) var activeTask: Task<Void, Never>?
    @ObservationIgnored private var jobToken = 0

    // Library
    /// Where every version is written the moment it exists. Nil keeps the versions in memory only.
    @ObservationIgnored public let library: ImageStudioLibrary?
    public var librarySelection = ImageStudioLibrarySelection()
    public var libraryQuery = ""
    public var libraryFilter: ImageStudioLibraryFilter = .all
    public var isSidebarCollapsed: Bool {
        didSet { if oldValue != isSidebarCollapsed { defaults.set(isSidebarCollapsed, forKey: Self.sidebarCollapsedKey) } }
    }
    /// The stored width of the library. The view clamps it to the window.
    public var sidebarWidth: CGFloat {
        didSet {
            // A write inside didSet does not call didSet again, so clamp and save in one pass.
            let clamped = ImageStudioSidebarMetrics.clamp(sidebarWidth)
            if clamped != sidebarWidth { sidebarWidth = clamped }
            if oldValue != clamped { defaults.set(Double(clamped), forKey: Self.sidebarWidthKey) }
        }
    }
    public var exportFormat: ImageStudioExportFormat {
        didSet { defaults.set(exportFormat.rawValue, forKey: Self.exportFormatKey) }
    }
    public var exportScale: ImageStudioExportScale {
        didSet { defaults.set(exportScale.rawValue, forKey: Self.exportScaleKey) }
    }
    /// What the root of a new family is: a capture by default, an import when the user brings a file.
    @ObservationIgnored private var rootOrigin: ImageStudioLibraryItem.Origin = .capture
    @ObservationIgnored public private(set) var lastReceipt: ImageStudioTrashReceipt?
    /// The full library floating over the canvas in a narrow window, opened from the slim strip. Never saved.
    public var isLibraryPeeking = false
    /// The library picture being opened. The canvas shows its thumbnail until the full file arrives.
    public private(set) var openingItem: ImageStudioLibraryItem?
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var openToken = UUID()
    /// How long a picture may take before its thumbnail stands in. Tests set zero.
    @ObservationIgnored var placeholderDelay: Duration = .milliseconds(120)
    /// The open whose clicked picture is still on its way from disk.
    @ObservationIgnored private var openPending: UUID?

    @ObservationIgnored let store: MiniBoxImageProviderStore
    @ObservationIgnored private let engine: MiniBoxImageGenerationEngine
    /// Runs every image job. The engine in the app; a stub in tests, so no test reaches a provider.
    @ObservationIgnored let runner: any ImageStudioImageRunning
    @ObservationIgnored let timings: ImageStudioTimingBook
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var pasteboard: NSPasteboard = .general
    @ObservationIgnored var saveFolder: URL

    public init(
        store: MiniBoxImageProviderStore = .shared,
        engine: MiniBoxImageGenerationEngine? = nil,
        runner: (any ImageStudioImageRunning)? = nil,
        defaults: UserDefaults = .standard,
        library: ImageStudioLibrary? = .shared
    ) {
        self.store = store
        let engine = engine ?? MiniBoxImageGenerationEngine(store: store)
        self.engine = engine
        self.runner = runner ?? engine
        timings = ImageStudioTimingBook(defaults: defaults)
        self.defaults = defaults
        self.library = library
        saveFolder = library?.exportFolder ?? ImageStudioLibrary.defaultRoot.appendingPathComponent("Exportadas", isDirectory: true)
        selectedModelID = store.selectedModelID
        aspectRatio = store.selectedAspectRatio
        resolution = store.defaultResolution
        isSidebarCollapsed = defaults.bool(forKey: Self.sidebarCollapsedKey)
        let width = defaults.double(forKey: Self.sidebarWidthKey)
        sidebarWidth = ImageStudioSidebarMetrics.clamp(width > 0 ? CGFloat(width) : ImageStudioSidebarMetrics.defaultWidth)
        let chatWidth = defaults.double(forKey: Self.chatDockWidthKey)
        chatDockWidth = chatWidth > 0 ? min(ImageStudioCanvasLayout.chatMaxWidth, max(ImageStudioCanvasLayout.chatMinWidth, CGFloat(chatWidth)))
            : ImageStudioCanvasLayout.chatDefaultWidth
        exportFormat = defaults.string(forKey: Self.exportFormatKey).flatMap(ImageStudioExportFormat.init(rawValue:)) ?? .png
        exportScale = defaults.string(forKey: Self.exportScaleKey).flatMap(ImageStudioExportScale.init(rawValue:)) ?? .original
    }

    // MARK: Versions

    public var original: ImageStudioVersion? { versions.first }
    public var selectedVersion: ImageStudioVersion? {
        versions.first { $0.id == selectedVersionID } ?? versions.last
    }
    /// The "before" side: the chosen compare version, else the parent of the selection, else the original.
    public var compareVersion: ImageStudioVersion? {
        if let id = compareVersionID, id != selectedVersion?.id, let match = versions.first(where: { $0.id == id }) { return match }
        if let parent = selectedVersion?.parentVersionID, let match = versions.first(where: { $0.id == parent }) { return match }
        return selectedVersion?.isOriginal == true || selectedVersion?.id == original?.id ? nil : original
    }
    public var canCompare: Bool { compareVersion != nil }

    /// The other generations, newest last, at most three. The original joins only when it is the one other version.
    public var branchVersions: [ImageStudioVersion] {
        guard versions.count >= 2, let selected = selectedVersion else { return [] }
        let others = versions.filter { $0.id != selected.id }
        let edits = others.filter { !$0.isOriginal }
        return Array((edits.isEmpty ? others : edits).suffix(3))
    }

    /// The original and the three newest edits.
    public var contactSheetVersions: [ImageStudioVersion] {
        guard let original else { return [] }
        return [original] + versions.dropFirst().suffix(3)
    }

    /// The prompt with the lens and light of the direction, so one click directs the shot.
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

    /// Starts over with one picture as `Original`. A capture is written to the library with its first edit.
    public func load(imageData: Data, sourceLabel: String) {
        cancel()
        let original = ImageStudioVersion(imageData: imageData, label: "Original", modelDisplayName: sourceLabel)
        versions = [original]
        rootOrigin = .capture
        resetCanvas(selecting: original.id)
        self.sourceLabel = sourceLabel
        lastError = nil
        providerNeedingKey = nil
        progressMessage = nil
    }

    private func resetCanvas(selecting id: UUID?) {
        selectedVersionID = id
        compareVersionID = nil
        isComparingBeforeAfter = false
        splitPosition = 0.5
        zoom = 1
        cropRect = nil
        isMaskBrushActive = false
        clearMask()
        pro.reset()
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

    /// Opens a picture file. With a library it is imported first, so it stays in the Biblioteca.
    func openImage(at url: URL) {
        dismissError()
        if library != nil {
            importImages([url])
            return
        }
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
        cropRect = nil
        if selectedVersion?.isOriginal == true { isComparingBeforeAfter = false }
        resetAdjustments()
    }

    /// Adds an edit made from `parentID` and selects it. Labels count up: v1, v2, v3. The version is written to the library.
    @discardableResult
    public func appendVersion(
        imageData: Data,
        prompt: String,
        model: MiniBoxImageModel,
        parentID: UUID?
    ) -> ImageStudioVersion {
        recordUndo()
        let version = ImageStudioVersion(
            imageData: imageData,
            label: parentID == nil ? "Original" : "v\(versions.count)",
            prompt: prompt,
            modelDisplayName: model.displayName,
            provider: model.provider,
            parentVersionID: parentID
        )
        if parentID == nil { rootOrigin = .generated }
        versions.append(version)
        selectedVersionID = version.id
        compareVersionID = parentID
        // The new picture shows alone; "Antes / Depois" opens the comparison.
        isComparingBeforeAfter = false
        if parentID == nil { sourceLabel = ImageStudioCatalog.dialName(model) }
        splitPosition = 0.5
        persist(version)
        return version
    }

    /// Adds a version made without an engine (crop, turn, mirror, size, copy) and selects it.
    @discardableResult
    func appendLocalVersion(imageData: Data, title: String, parentID: UUID) -> ImageStudioVersion {
        recordUndo()
        let version = ImageStudioVersion(imageData: imageData, label: "v\(versions.count)", prompt: title,
                                         modelDisplayName: ImageStudioVersion.localModelName, parentVersionID: parentID)
        versions.append(version)
        selectedVersionID = version.id
        compareVersionID = parentID
        isComparingBeforeAfter = false
        splitPosition = 0.5
        persist(version)
        return version
    }

    nonisolated static func clampSplit(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 0.5 }
        return min(0.95, max(0.05, value))
    }

    // MARK: Library

    /// The library item of the selected version, once it is written.
    public var selectedItem: ImageStudioLibraryItem? { selectedVersion.flatMap { library?.item($0.id) } }
    public var isSelectedFavorite: Bool { selectedItem?.favorite ?? false }

    /// The name the canvas shows for the selected picture.
    public var selectedTitle: String {
        if let item = selectedItem { return item.title }
        guard let version = selectedVersion else { return "" }
        if version.isOriginal, version.prompt == nil { return sourceLabel }
        return version.prompt.map { ImageStudioLibraryItem(fileName: "", label: version.label, prompt: $0, model: "", origin: .edited,
                                                            pixelWidth: 0, pixelHeight: 0).title } ?? version.label
    }

    /// Writes `version` (and the versions it came from) to the library. Returns its item, or nil without a library.
    @discardableResult
    func persist(_ version: ImageStudioVersion) -> ImageStudioLibraryItem? {
        guard let library else { return nil }
        if let item = library.item(version.id) { return item }
        var lineage = version.id
        if let parentID = version.parentVersionID {
            if let parent = versions.first(where: { $0.id == parentID }), parent.id != version.id {
                lineage = persist(parent)?.lineageID ?? parentID
            } else if let parentItem = library.item(parentID) {
                lineage = parentItem.lineageID
            }
        }
        let origin: ImageStudioLibraryItem.Origin = version.parentVersionID != nil ? .edited
            : version.provider != nil ? .generated : rootOrigin
        let name: String? = version.parentVersionID == nil && version.prompt == nil && origin == .capture ? sourceLabel : nil
        do {
            return try library.add(imageData: version.imageData, id: version.id, label: version.label, prompt: version.prompt,
                                   model: version.modelDisplayName, provider: version.provider?.rawValue,
                                   ratio: aspectRatio == .auto ? nil : aspectRatio.rawValue, parentID: version.parentVersionID,
                                   lineageID: lineage, origin: origin, name: name, createdAt: version.createdAt)
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// Opens a library picture with every version of its family, so the version strip shows them.
    /// Files are read off the main actor: first the picture that was clicked, then the rest of the family.
    /// The returned task finishes when the whole family is on the canvas. A newer open makes an older one stop.
    @discardableResult
    public func open(_ item: ImageStudioLibraryItem) -> Task<Void, Never>? {
        guard let library else { return nil }
        if versions.contains(where: { $0.id == item.id }) {
            select(item.id)
            return nil
        }
        openTask?.cancel()
        let token = UUID()
        openToken = token
        openPending = token
        openingItem = nil
        let family = library.lineage(of: item)
        let load = library.loadData
        let clickedURL = library.imageURL(item)
        let rest = family.filter { $0.id != item.id }.map { ($0, library.imageURL($0)) }
        // A slow disk shows the thumbnail and "Abrindo…" after a beat; a fast one never flashes it.
        let delay = placeholderDelay
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, self.openPending == token else { return }
            self.openingItem = item
        }
        let task = Task { [weak self] in
            let opened = await Task.detached(priority: .userInitiated) { () -> (Data, ImageStudioThumbnailCache.Box?)? in
                guard let data = try? load(clickedURL) else { return nil }
                return (data, StudioImageCache.decode(data).map(ImageStudioThumbnailCache.Box.init))
            }.value
            guard let self, self.openToken == token, !Task.isCancelled else { return }
            self.openPending = nil
            self.openingItem = nil
            if let decoded = opened?.1 { StudioImageCache.store(decoded.image, id: item.id) }
            guard let clicked = opened?.0 else {
                self.lastError = ImageStudioLibraryError.missingFile.errorDescription
                return
            }
            let familyIDs = Set(family.map(\.id))
            if self.versions.contains(where: { familyIDs.contains($0.id) }) {
                // Same family already on the canvas (Desfazer, a toast): slot the picture in without a reset.
                self.mergeFamily(family, loaded: [(item, clicked)])
                self.select(item.id)
            } else {
                self.versions = [Self.version(item, data: clicked)]
                self.rootOrigin = family.first?.origin ?? .imported
                self.sourceLabel = family.first?.title ?? item.title
                self.resetCanvas(selecting: item.id)
            }
            self.lastError = nil
            self.providerNeedingKey = nil
            let present = Set(self.versions.map(\.id))
            let missing = rest.filter { !present.contains($0.0.id) }
            guard !missing.isEmpty else { return }
            let others = await Task.detached(priority: .utility) {
                missing.compactMap { member, url in (try? load(url)).map { (member, $0) } }
            }.value
            guard self.openToken == token, !Task.isCancelled else { return }
            self.mergeFamily(family, loaded: others)
        }
        openTask = task
        return task
    }

    /// Waits until the last `open` has put its whole family on the canvas.
    public func waitForOpen() async { await openTask?.value }

    nonisolated static func version(_ member: ImageStudioLibraryItem, data: Data) -> ImageStudioVersion {
        ImageStudioVersion(id: member.id, imageData: data, label: member.label, prompt: member.prompt,
                           modelDisplayName: member.model, provider: member.provider.flatMap(MiniBoxImageProvider.init(rawValue:)),
                           createdAt: member.createdAt, parentVersionID: member.parentID)
    }

    /// Puts the family in order around what is already on the canvas: the selection stays, and a version made while the
    /// family was loading stays at the end.
    private func mergeFamily(_ family: [ImageStudioLibraryItem], loaded: [(ImageStudioLibraryItem, Data)]) {
        let current = Dictionary(versions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let fresh = Dictionary(loaded.map { ($0.0.id, Self.version($0.0, data: $0.1)) }, uniquingKeysWith: { first, _ in first })
        let familyIDs = Set(family.map(\.id))
        let ordered = family.compactMap { current[$0.id] ?? fresh[$0.id] }
        versions = ordered + versions.filter { !familyIDs.contains($0.id) }
    }

    /// Imports files into the library and opens the first one.
    @discardableResult
    public func importImages(_ urls: [URL]) -> [ImageStudioLibraryItem] {
        guard let library else {
            if let url = urls.first { openImage(at: url) }
            return []
        }
        let items = library.importFiles(urls)
        if let first = items.first { open(first) } else if !urls.isEmpty { lastError = ImageStudioLibraryError.notAnImage.errorDescription }
        return items
    }

    /// Imports a picture that came as data (a drop from another app) and opens it.
    @discardableResult
    public func importImageData(_ data: Data, name: String?) -> ImageStudioLibraryItem? {
        guard let library else {
            load(imageData: data, sourceLabel: name ?? "Imagem")
            return nil
        }
        do {
            let item = try library.importData(data, name: name)
            open(item)
            return item
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    public func toggleFavorite() {
        guard let version = selectedVersion, let item = persist(version) else { return }
        library?.setFavorite(item.id, !item.favorite)
    }

    public func renameSelected(_ name: String) {
        guard let version = selectedVersion, let item = persist(version) else { return }
        library?.rename(item.id, to: name)
        if version.isOriginal { sourceLabel = library?.item(item.id)?.title ?? sourceLabel }
    }

    /// Runs a crop, turn, mirror, size change or copy off the main thread and adds the result as a new version.
    @discardableResult
    public func applyLocalEdit(_ edit: ImageStudioLocalEdit) async -> ImageStudioVersion? {
        guard let base = selectedVersion, !isApplyingEdit else { return nil }
        isApplyingEdit = true
        defer { isApplyingEdit = false }
        let data = base.imageData
        let result = await Task.detached(priority: .userInitiated) { ImageStudioImageOps.apply(edit, to: data) }.value
        guard let result else {
            lastError = "Não consegui editar essa imagem."
            return nil
        }
        // The user may have opened another picture meanwhile; then the edit goes to the library only.
        guard versions.contains(where: { $0.id == base.id }) else {
            if let library, let parent = library.item(base.id) {
                _ = try? library.add(imageData: result, label: "v\(library.lineage(of: parent).count)", prompt: edit.title,
                                     model: ImageStudioVersion.localModelName, parentID: base.id, lineageID: parent.lineageID, origin: .edited)
            }
            return nil
        }
        if case .crop = edit { cropRect = nil }
        return appendLocalVersion(imageData: result, title: edit.title, parentID: base.id)
    }

    /// Opens the crop on the selected picture with the last aspect.
    public func beginCrop() {
        guard let version = selectedVersion else { return }
        isMaskBrushActive = false
        isComparingBeforeAfter = false
        zoom = 1
        cropRect = ImageStudioImageOps.centeredCrop(ratio: cropAspect.ratio, imageSize: Self.pixelSize(of: version.imageData) ?? .zero)
    }

    /// Picks an aspect and shows the largest centered crop of it.
    public func setCropAspect(_ aspect: ImageStudioCropAspect) {
        cropAspect = aspect
        guard let version = selectedVersion else { return }
        if aspect == .free, cropRect != nil { return }
        cropRect = ImageStudioImageOps.centeredCrop(ratio: aspect.ratio, imageSize: Self.pixelSize(of: version.imageData) ?? .zero)
    }

    public func cancelCrop() { cropRect = nil }

    /// Moves the pictures to the Trash, takes them off the canvas and offers Desfazer.
    @discardableResult
    public func delete(_ ids: [UUID]) -> ImageStudioTrashReceipt? {
        let receipt = library?.delete(ids)
        removeFromCanvas(Set(ids))
        librarySelection.ids.subtract(ids)
        if let receipt {
            lastReceipt = receipt
            if NSApp != nil {
                let count = receipt.entries.count
                ToastHUD.shared.show(title: count == 1 ? "Imagem no Lixo" : "\(count) imagens no Lixo",
                                     subtitle: receipt.entries.first?.item.title, symbolName: "trash.fill",
                                     accent: StudioDusk.danger, duration: 6, actionTitle: "Desfazer") { [weak self] in
                    self?.undoDelete(receipt)
                }
            }
        }
        return receipt
    }

    /// Deletes the picture on the canvas. A capture that was never written only leaves the canvas.
    public func deleteSelected() {
        guard let version = selectedVersion else { return }
        if library?.item(version.id) == nil {
            removeFromCanvas([version.id])
        } else {
            delete([version.id])
        }
    }

    public func undoDelete(_ receipt: ImageStudioTrashReceipt) {
        guard let library else { return }
        let restored = library.undo(receipt)
        if lastReceipt == receipt { lastReceipt = nil }
        if let first = restored.first { open(first) }
    }

    private func removeFromCanvas(_ ids: Set<UUID>) {
        guard versions.contains(where: { ids.contains($0.id) }) else { return }
        forgetVersions(ids)
        let selected = selectedVersion
        versions.removeAll { ids.contains($0.id) }
        if let selected, ids.contains(selected.id) {
            let parent = selected.parentVersionID.flatMap { id in versions.first { $0.id == id } }
            resetCanvas(selecting: (parent ?? versions.last)?.id)
        }
        if versions.isEmpty { resetCanvas(selecting: nil) }
    }

    // MARK: Zoom

    /// Opens the conversation where its answer can be read: a column, also in a narrow window (the picture moves over).
    public func revealChat() {
        isChatDrawerOpen = true
        if chatDock != .auto { chatDock = .expanded }
    }

    /// ⌘= and ⌘−: a step around the middle of the viewport (the pan grows with the picture, so the middle stays put).
    public func zoomIn() { stepZoom(to: min(ImageStudioViewport.maxZoom, (zoom * 1.25 * 100).rounded() / 100)) }
    public func zoomOut() { stepZoom(to: max(ImageStudioViewport.minZoom, (zoom / 1.25 * 100).rounded() / 100)) }
    public func zoomToFit() {
        zoom = 1
        pro.pan = .zero
    }

    private func stepZoom(to next: CGFloat) {
        let ratio = next / max(0.0001, zoom)
        pro.pan = CGSize(width: pro.pan.width * ratio, height: pro.pan.height * ratio)
        zoom = next
    }

    // MARK: Mask

    /// A painted stroke or a pro selection.
    public var hasMask: Bool { maskStrokes.contains { !$0.isEmpty } || hasSelection }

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
        pro.mask = nil
        pro.maskSource = nil
        pro.lassoPoints = []
    }

    /// Takes the last stroke off once the pro brush has turned it into selection.
    func removeLastMaskStroke() {
        guard !maskStrokes.isEmpty else { return }
        maskStrokes.removeLast()
        if !maskStrokeWidths.isEmpty { maskStrokeWidths.removeLast() }
    }

    nonisolated static func clampUnit(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(1, max(0, point.x.isFinite ? point.x : 0)), y: min(1, max(0, point.y.isFinite ? point.y : 0)))
    }

    /// A black picture with the painted area in white, at `size` pixels. Nil without strokes.
    /// The pro selection and any painted strokes together, at `size` pixels.
    public func renderMaskPNGData(size: CGSize) -> Data? {
        let strokes = Self.renderMask(strokes: maskStrokes, radii: maskStrokeWidths, size: size)
        guard let selection = pro.mask, !selection.isEmpty else { return strokes }
        var combined = selection.scaled(width: Int(size.width.rounded()), height: Int(size.height.rounded()))
        if let strokes, let image = ImageStudioImageOps.cgImage(from: strokes), let painted = ImageStudioMask(image: image) {
            combined = combined.combined(with: painted, .add)
        }
        return combined.grayImage.flatMap(Self.pngData(from:))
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
        cropRect = nil
        // The source is written now, so a result that arrives after another picture was opened still finds its family.
        if let base { persist(base) }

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

        prompt = ""
        return runImageJob(request, label: text, model: model, parentID: base?.id, session: session, clearsSelection: mask != nil)
    }

    /// Runs one image job with the runner: progress in the pill, the result as the next version (a layer over `parentID`),
    /// one short line in the conversation, and the time it took kept for the next estimate.
    @discardableResult
    func runImageJob(_ request: MiniBoxImageEditRequest, label text: String, model: MiniBoxImageModel, parentID: UUID?,
                     session: PrismCardSession?, clearsSelection: Bool, onEnd: (@MainActor () -> Void)? = nil) -> Task<Void, Never> {
        cancel()
        jobToken &+= 1
        let token = jobToken
        isGenerating = true
        lastError = nil
        providerNeedingKey = nil
        progressMessage = "Enviando para \(model.provider.shortName)…"
        let runner = self.runner
        let profile = session?.resolvedExecutionProfile(for: .quickSummary) ?? PrismConfigStore.shared.routing.summary

        let onProgress: @Sendable (MiniBoxImageProgress) -> Void = { [weak self] progress in
            Task { @MainActor in
                guard let self, self.jobToken == token, self.isGenerating else { return }
                self.progressMessage = progress.message
            }
        }
        let task = Task { @MainActor [weak self] in
            // A newer job owns the canvas now: only this job's own end (done, failed or stopped) calls `onEnd`.
            defer { if let self, self.jobToken == token || !self.isGenerating { onEnd?() } }
            do {
                let result = try await runner.run(request, profile: profile, onProgress: onProgress)
                try Task.checkCancellation()
                guard let self, self.jobToken == token else { return }
                let onCanvas = parentID.map { id in self.versions.contains { $0.id == id } } ?? self.versions.isEmpty
                if onCanvas || self.library == nil {
                    let version = self.appendVersion(imageData: result.imageData, prompt: text, model: model, parentID: parentID)
                    if clearsSelection { self.clearMask(); self.isMaskBrushActive = false }
                    session?.recordImageStudioTurn(prompt: text, version: version, elapsedSeconds: result.elapsedSeconds, note: result.textNote)
                } else {
                    self.storeArrivedElsewhere(result.imageData, prompt: text, model: model, parentID: parentID)
                }
                self.lastElapsedSeconds = result.elapsedSeconds
                self.timings.record(model.id, seconds: result.elapsedSeconds)
                self.finish(token)
            } catch {
                guard let self, self.jobToken == token else { return }
                self.fail(error, provider: model.provider, token: token)
            }
        }
        activeTask = task
        return task
    }

    /// A result whose source is no longer on the canvas goes to the library, and a toast offers to open it.
    private func storeArrivedElsewhere(_ data: Data, prompt: String, model: MiniBoxImageModel, parentID: UUID?) {
        guard let library else { return }
        let parent = parentID.flatMap { library.item($0) }
        let label = parent.map { "v\(library.lineage(of: $0).count)" } ?? "Original"
        guard let item = try? library.add(imageData: data, label: label, prompt: prompt, model: model.displayName,
                                          provider: model.provider.rawValue, parentID: parent?.id, lineageID: parent?.lineageID,
                                          origin: parent == nil ? .generated : .edited) else { return }
        if NSApp != nil {
            ToastHUD.shared.show(title: "\(item.label) pronta na Biblioteca", subtitle: item.title, symbolName: "photo.on.rectangle.angled",
                                 accent: StudioDusk.accent, duration: 6, actionTitle: "Abrir") { [weak self] in self?.open(item) }
        }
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

    /// Writes the selected version as PNG in the save folder and returns the file.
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
            try ImageStudioLibrary.atomicWrite(data, to: url)
            if let item = persist(version) { library?.markSaved(item.id) }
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

    /// Exports the selected picture with the chosen format and size into Exportadas (or `folder`), and offers Mostrar.
    @discardableResult
    public func exportSelected(to folder: URL? = nil, fileName: String? = nil) -> URL? {
        guard let version = selectedVersion, let item = persist(version) else { return saveCurrentPNG() }
        return export([item.id], to: folder, fileName: fileName).first
    }

    /// Exports library pictures. Returns the files written.
    @discardableResult
    public func export(_ ids: [UUID], to folder: URL? = nil, fileName: String? = nil) -> [URL] {
        guard let library else { return [] }
        var urls: [URL] = []
        for id in ids {
            guard let item = library.item(id) else { continue }
            do {
                urls.append(try library.export(item, format: exportFormat, scale: exportScale, to: folder,
                                               fileName: ids.count == 1 ? fileName : nil))
            } catch {
                lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
        if let first = urls.first, NSApp != nil {
            ToastHUD.shared.show(title: urls.count == 1 ? "\(exportFormat.title) salvo" : "\(urls.count) imagens salvas",
                                 subtitle: first.lastPathComponent, symbolName: "square.and.arrow.down.fill",
                                 accent: MiniBoxTheme.signalGreen, duration: 5, actionTitle: "Mostrar") {
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            }
        }
        return urls
    }

    /// Shows the file of the selected picture in Finder, writing it first when needed.
    public func revealSelectedInFinder() {
        guard let version = selectedVersion, let library, let item = persist(version) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([library.imageURL(item)])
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

extension ImageStudioVersion {
    /// The engine name of a crop, a turn, a mirror, a size change or a copy.
    static let localModelName = "Estúdio"

    @MainActor func showOnDesktop(scale: MiniBoxScaleMetrics) {
        guard let image = NSImage(data: imageData) else { return }
        MiniBoxDesktopCard.show(id: id, key: "minibox.prism.imageFrame", title: label + " · " + modelDisplayName, scale: scale) {
            Image(nsImage: image).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous))
        }
    }
}

/// The width of the library column: dragged by its edge, stored, and kept inside the window.
enum ImageStudioSidebarMetrics {
    static let defaultWidth: CGFloat = 272
    static let minWidth: CGFloat = 212
    static let maxWidth: CGFloat = 440
    /// The canvas keeps at least this much room next to the library.
    static let minCanvas: CGFloat = 420
    /// The left margin of the floating library panel.
    static let inset: CGFloat = 12
    /// The slim strip of thumbnails that stands in for the library in a narrow window.
    static let slimWidth: CGFloat = 64
    /// Below this width the library is the slim strip, so the picture keeps the room.
    static let slimBelow: CGFloat = 900
    /// Next to the full library, the canvas keeps at least this share of the width.
    static let canvasShare: CGFloat = 0.70

    /// How the library shows: not at all, as the slim strip, or in full.
    enum Mode: Equatable { case hidden, slim, full }

    /// The user's own choice wins: collapsed stays collapsed at every width. Otherwise the width decides.
    /// Neither rule writes anything back, so the saved width and the saved choice come back as they were in a wide window.
    static func mode(available: CGFloat, collapsed: Bool, hasLibrary: Bool = true, drawerOpen: Bool = false) -> Mode {
        guard hasLibrary, !collapsed, !drawerOpen else { return .hidden }
        return available < slimBelow ? .slim : .full
    }

    /// Clamps a stored or dragged width. With `available`, the canvas keeps `canvasShare` of it and at least `minCanvas`.
    static func clamp(_ width: CGFloat, available: CGFloat? = nil) -> CGFloat {
        let value = width.isFinite ? width : defaultWidth
        var upper = maxWidth
        if let available {
            upper = min(upper, max(minWidth, min(available * (1 - canvasShare) - inset, available - minCanvas - inset)))
        }
        return min(upper, max(minWidth, value)).rounded(.down)
    }
}

// MARK: - View

/// The Estúdio: the Biblioteca on the left, the picture in the middle with its versions under it, the tools on the right,
/// and one composer at the bottom, all in dusk glass. The conversation, when asked, takes its own column on the right
/// (or a slim bar in a narrow window): it pushes the picture, never covers it (W16Y).
struct ChatImageStudioView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.miniboxIsGlassShell) private var glassShell
    @Bindable var state: ChatImageStudioState
    let session: PrismCardSession?
    var drawer: AnyView? = nil
    var onClose: () -> Void = {}
    var onOpenChat: () -> Void = {}
    var onAskChat: (String, String) -> Void = { _, _ in }
    var onConfigure: () -> Void = { MiniBoxImageStudioBus.openImageSettings() }
    /// Fixed "now" for previews, so the days of the library stay stable.
    var now: Date? = nil

    enum Pop: Hashable { case engine, lens, light, ratio, direction, presets, export, resize, flip, brush }

    @State private var voice = MiniBoxVoiceDictationController()
    @State private var pop: Pop?
    @State private var isRenaming = false
    @State private var renameText = ""
    @State private var liveSidebarWidth: CGFloat?
    @State private var liveChatWidth: CGFloat?
    @State private var isDropTargeted = false
    @State private var resizeWidthText = ""
    @FocusState private var promptFocused: Bool
    @Environment(\.imageStudioHidesDrawerContent) private var hidesDrawerContent
    @FocusState private var renameFocused: Bool

    /// The pro tools, the rail and the inspector show only with a picture on the canvas and no crop open.
    private var showsPro: Bool { state.openingItem == nil && state.selectedVersion != nil && state.cropRect == nil }

    /// The three columns for this window: library, canvas and chat, side by side (W16Y: the chat never covers the canvas).
    private func studioFrame(_ size: CGSize) -> ImageStudioCanvasLayout.Frame {
        ImageStudioCanvasLayout.frame(size: size, hasLibrary: state.library != nil, libraryCollapsed: state.isSidebarCollapsed,
                                      libraryWidth: liveSidebarWidth ?? state.sidebarWidth,
                                      hasChat: drawer != nil, chatOpen: state.isChatDrawerOpen, chatChoice: state.chatDock,
                                      chatWidth: liveChatWidth ?? state.chatDockWidth,
                                      hasPicture: state.selectedVersion != nil && state.openingItem == nil,
                                      inspectorOpen: showsPro && state.pro.isInspectorOpen,
                                      inspectorWidth: ImageStudioCanvasLayout.inspectorWidth(text: metrics.text))
    }

    var body: some View {
        GeometryReader { proxy in
            let frame = studioFrame(proxy.size)
            let available = proxy.size.width - frame.dock.width
            let mode = frame.libraryMode
            let sidebarWidth: CGFloat = switch mode {
            case .full: ImageStudioSidebarMetrics.clamp(liveSidebarWidth ?? state.sidebarWidth, available: available)
            case .slim: ImageStudioSidebarMetrics.slimWidth
            case .hidden: 0
            }
            let column = frame.library?.width ?? 0
            let canvas = frame.canvas.size
            HStack(spacing: 0) {
                if mode == .full, let library = state.library {
                    ImageStudioSidebar(state: state, library: library, now: now ?? Date(), onRename: { _ in startRename() })
                        .frame(width: sidebarWidth)
                        .padding(.vertical, 12)
                        .overlay(alignment: .trailing) { resizeHandle(available: available) }
                        .padding(.leading, ImageStudioSidebarMetrics.inset)
                        .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                } else if mode == .slim, let library = state.library {
                    ImageStudioSlimLibrary(state: state, library: library, isPeeking: state.isLibraryPeeking) {
                        withAnimation(StudioDusk.spring(reduceMotion, response: 0.32)) { state.isLibraryPeeking.toggle() }
                    }
                    .frame(width: sidebarWidth)
                    .padding(.vertical, 12)
                    .padding(.leading, ImageStudioSidebarMetrics.inset)
                    .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                }
                canvasView(canvas, frame: frame)
                    .frame(width: canvas.width, height: canvas.height)
                    .clipped()
                if let drawer {
                    switch frame.dock {
                    case .column(let width):
                        drawerPanel(drawer)
                            .frame(width: width)
                            .overlay(alignment: .leading) { chatResizeHandle(window: proxy.size.width) }
                            .studioRegion("drawer")
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    case .slim:
                        chatSlimBar
                            .frame(width: ImageStudioCanvasLayout.chatSlimWidth)
                            .studioRegion("drawer")
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    case .none:
                        EmptyView()
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                if mode == .slim, state.isLibraryPeeking, let library = state.library {
                    peek(library, width: min(ImageStudioSidebarMetrics.clamp(state.sidebarWidth), available - column - 48))
                        .padding(.leading, column)
                        .transition(.opacity)
                }
            }
            .onChange(of: mode) { _, _ in state.isLibraryPeeking = false }
        }
        .background { if !glassShell { ImageStudioBackdrop() } }
        .preferredColorScheme(.dark)
        .animation(StudioDusk.spring(reduceMotion, response: 0.38), value: state.isSidebarCollapsed)
        .animation(StudioDusk.motion(reduceMotion), value: state.isChatDrawerOpen)
        .animation(StudioDusk.motion(reduceMotion), value: state.chatDock)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.isGenerating)
        .animation(StudioDusk.motion(reduceMotion), value: state.selectedVersionID)
        .onAppear {
            state.refreshImageAccount()
            state.library?.loadIfNeeded()
            voice.onTranscript = { [state] text, _ in state.prompt = text }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in state.refreshImageAccount() }
        .onDisappear { voice.stopListening(commitFinal: false) }
        .onChange(of: state.selectedVersionID) { _, _ in isRenaming = false }
    }

    // MARK: Peek

    /// The full library floating over the canvas next to the slim strip. Esc, a click on the canvas or the strip's button closes it.
    private func peek(_ library: ImageStudioLibrary, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.32)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(StudioDusk.spring(reduceMotion, response: 0.32)) { state.isLibraryPeeking = false } }
                .accessibilityHidden(true)
            ImageStudioSidebar(state: state, library: library, now: now ?? Date(), onRename: { _ in
                state.isLibraryPeeking = false
                startRename()
            })
            .frame(width: max(ImageStudioSidebarMetrics.minWidth, width))
            .padding(.vertical, 12)
            .padding(.leading, 8)
            .shadow(color: .black.opacity(0.45), radius: 24, x: 8)
            .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
            Button("") { withAnimation(StudioDusk.spring(reduceMotion, response: 0.32)) { state.isLibraryPeeking = false } }
                .keyboardShortcut(.cancelAction)
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }

    // MARK: Sidebar edge

    private func resizeHandle(available: CGFloat) -> some View {
        Color.clear
            .frame(width: 12)
            .contentShape(Rectangle())
            .offset(x: 9)
            .onContinuousHover { phase in
                switch phase {
                case .active: NSCursor.resizeLeftRight.set()
                case .ended: NSCursor.arrow.set()
                }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { value in
                let start = ImageStudioSidebarMetrics.clamp(state.sidebarWidth, available: available)
                liveSidebarWidth = ImageStudioSidebarMetrics.clamp(start + value.translation.width, available: available)
            }.onEnded { _ in
                if let width = liveSidebarWidth { state.sidebarWidth = width }
                liveSidebarWidth = nil
            })
            .onTapGesture(count: 2) { state.sidebarWidth = ImageStudioSidebarMetrics.defaultWidth }
            .accessibilityLabel("Largura da biblioteca")
    }

    // MARK: Canvas

    private func canvasView(_ canvas: CGSize, frame: ImageStudioCanvasLayout.Frame) -> some View {
        let opening = state.library.flatMap { library in state.openingItem.map { (library, $0) } }
        let version = opening == nil ? state.selectedVersion : nil
        let showsPro = version != nil && state.cropRect == nil
        // Side by side shows two pictures in one frame, so the frame is twice as wide for its height.
        let pairs = showsPro && state.pro.isSideBySide && state.compareVersion != nil
        let aspect = opening.flatMap { Self.aspect(of: $0.1) } ?? version.flatMap(StudioImageCache.aspect).map { pairs ? $0 * 2 : $0 }
        // The inspector always takes a column (W16Y): the frame already made the room for it, or it does not show.
        let layout = ImageStudioCanvasLayout.make(canvas: canvas, imageAspect: aspect,
                                                  showsRail: version != nil, showsStrip: opening == nil && state.versions.count > 1,
                                                  showsTools: version != nil,
                                                  inspector: showsPro ? frame.inspector : 0)
        return ZStack(alignment: .topLeading) {
            if let version {
                // The whole free room is the picture's viewport: zoom grows the picture into it, then pans.
                ImageStudioHeroView(state: state, version: version, viewport: layout.heroArea.size, fit: layout.hero.size)
                    .frame(width: layout.heroArea.width, height: layout.heroArea.height)
                    .studioRegion("viewport")
                    .offset(x: layout.heroArea.minX, y: layout.heroArea.minY)
                    .transition(.opacity)
            } else if let opening {
                openingStage(opening.0, opening.1)
                    .frame(width: layout.hero.width, height: layout.hero.height)
                    .offset(x: layout.hero.minX, y: layout.hero.minY)
                    .transition(.opacity)
            } else {
                emptyStage
                    .frame(width: layout.heroArea.width, height: layout.heroArea.height)
                    .offset(x: layout.heroArea.minX, y: layout.heroArea.minY)
            }
            if isDropTargeted {
                RoundedRectangle(cornerRadius: StudioDusk.panelRadius, style: .continuous)
                    .strokeBorder(StudioDusk.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .overlay(Label("Soltar para importar", systemImage: "square.and.arrow.down")
                        .font(metrics.font(14, weight: .semibold)).foregroundStyle(StudioDusk.ink)
                        .padding(.horizontal, 16).frame(height: 38).studioGlass(Capsule(style: .circular)))
                    .frame(width: layout.heroArea.width, height: layout.heroArea.height)
                    .offset(x: layout.heroArea.minX, y: layout.heroArea.minY)
                    .allowsHitTesting(false)
            }
            header(layout, frame: frame)
                .studioRegion("header")
                .frame(width: layout.header.width, height: layout.header.height)
                .offset(x: layout.header.minX, y: layout.header.minY)
            if let rail = layout.rail {
                toolRail(height: rail.height)
                    .studioRegion("rail")
                    .frame(width: rail.width, height: rail.height, alignment: .top)
                    .offset(x: rail.minX, y: rail.minY)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            if let tools = layout.tools {
                ImageStudioToolPalette(state: state)
                    .studioRegion("tools")
                    .frame(width: tools.width, height: tools.height, alignment: .top)
                    .offset(x: tools.minX, y: tools.minY)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            if let panel = layout.inspector {
                ImageStudioInspector(state: state, session: session, onConfigure: onConfigure)
                    .frame(width: panel.width, height: panel.height)
                    .studioRegion("inspector")
                    .offset(x: panel.minX, y: panel.minY)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            if let strip = layout.strip {
                ImageStudioVersionStrip(state: state, cache: state.library?.thumbnails ?? Self.memoryThumbnails)
                    .frame(maxWidth: strip.width)
                    .fixedSize(horizontal: false, vertical: true)
                    .studioRegion("strip")
                    .frame(width: strip.width, height: strip.height)
                    .offset(x: strip.minX, y: strip.minY)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if state.cropRect != nil, layout.header.width < 600 {
                cropAspects
                    .frame(width: layout.composer.width, height: layout.composer.height)
                    .offset(x: layout.composer.minX, y: layout.composer.minY)
                    .transition(.opacity)
            } else {
                composer(width: layout.composer.width)
                    .studioRegion("composer")
                    .frame(width: layout.composer.width, height: layout.composer.height)
                    .offset(x: layout.composer.minX, y: layout.composer.minY)
            }
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { ImageStudioDrop.accept($0, state: state) }
        .animation(StudioDusk.motion(reduceMotion), value: state.versions.count > 1)
        .animation(StudioDusk.motion(reduceMotion), value: version == nil)
        .animation(StudioDusk.motion(reduceMotion), value: state.pro.isInspectorOpen)
        .onChange(of: state.cropRect == nil) { _, closed in
            if closed, state.pro.tool == .crop { state.pro.tool = .select }
        }
        .animation(StudioDusk.spring(reduceMotion, response: 0.24), value: isDropTargeted)
    }

    private static let memoryThumbnails = ImageStudioThumbnailCache()

    // MARK: Header

    /// What the header says instead of the title while it matters: the work in progress, a problem, or the brush's
    /// options (a tool options bar, as in pro editors). Nil when there is nothing to say. Never drawn over the picture.
    private enum HeaderStatus: Equatable { case progress, error(String), brush }

    /// The brush's size and "Limpar" show here only while the inspector, which has its own brush size, is hidden:
    /// one control for one thing.
    private func headerStatus(inspectorShows: Bool) -> HeaderStatus? {
        if state.isGenerating { return .progress }
        if let error = state.lastError ?? state.library?.lastError { return .error(error) }
        if state.isMaskBrushActive, state.selectedVersion != nil, state.cropRect == nil, !inspectorShows { return .brush }
        return nil
    }

    private func header(_ layout: ImageStudioCanvasLayout, frame: ImageStudioCanvasLayout.Frame) -> some View {
        let chatIsColumn = if case .column = frame.dock { true } else { false }
        let headerStatus = headerStatus(inspectorShows: layout.inspector != nil)
        return HStack(spacing: 10) {
            if state.library != nil, !chatIsColumn {
                StudioToolButton(symbol: "sidebar.left", name: state.isSidebarCollapsed ? "Mostrar a biblioteca" : "Esconder a biblioteca", shortcut: "⌃⌘B",
                                 tooltipSide: .bottom, isOn: !state.isSidebarCollapsed) {
                    withAnimation(StudioDusk.spring(reduceMotion, response: 0.38)) { state.isSidebarCollapsed.toggle() }
                }
                .keyboardShortcut("b", modifiers: [.command, .control])
            }
            if state.cropRect != nil {
                cropBar(compact: layout.header.width < 600)
            } else if let version = state.selectedVersion {
                if let status = headerStatus { statusView(status) } else { titleChip(version) }
                Spacer(minLength: 8)
                // A narrow canvas gives the room to the title; zoom stays on pinch and ⌘= / ⌘− / ⌘0.
                if layout.header.width >= 600 { zoomPill }
                zoomKeys
                historyButtons
            } else {
                if let status = headerStatus {
                    statusView(status)
                } else {
                    Text("Estúdio").font(metrics.font(17, weight: .semibold)).foregroundStyle(StudioDusk.ink)
                }
                Spacer(minLength: 8)
            }
            if state.cropRect == nil, state.selectedVersion != nil {
                StudioToolButton(symbol: "sidebar.right",
                                 name: frame.inspectorBlocked ? "Painel: a janela está estreita demais" :
                                     state.pro.isInspectorOpen ? "Esconder o painel" : "Mostrar o painel",
                                 tooltipSide: .bottom, isOn: state.pro.isInspectorOpen && !frame.inspectorBlocked) {
                    withAnimation(StudioDusk.motion(reduceMotion)) {
                        // No room for the open panel: the click makes the room (the chat folds to its bar) instead of closing it.
                        if frame.inspectorBlocked, case .column = frame.dock { state.chatDock = .collapsed } else { state.pro.isInspectorOpen.toggle() }
                    }
                }
            }
            if state.cropRect == nil {
                StudioToolButton(symbol: "bubble.left.and.text.bubble.right",
                                 name: state.isChatDrawerOpen && drawer != nil ? "Fechar a conversa" : "Abrir a conversa", shortcut: "⌃⌘C",
                                 tooltipSide: .bottom, isOn: drawer != nil && state.isChatDrawerOpen, action: toggleChat)
                    .keyboardShortcut("c", modifiers: [.command, .control])
                if drawer != nil {
                    StudioToolButton(symbol: "xmark", name: "Fechar o Estúdio", tooltipSide: .bottom, action: onClose)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }

    private func toggleChat() {
        guard drawer != nil else { return onOpenChat() }
        withAnimation(StudioDusk.motion(reduceMotion)) { state.isChatDrawerOpen.toggle() }
    }

    @ViewBuilder private func statusView(_ status: HeaderStatus) -> some View {
        Group {
            switch status {
            case .progress: progressPill
            case .error(let message): errorPill(message)
            case .brush: brushRow
            }
        }
        .layoutPriority(-1)
        .transition(.opacity)
    }

    private func titleChip(_ version: ImageStudioVersion) -> some View {
        let meta = [version.label, Self.engineName(version), ChatImageStudioState.pixelSize(of: version.imageData)
            .map { "\(Int($0.width))×\(Int($0.height))" }].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if isRenaming {
                    TextField("", text: $renameText, prompt: Text("Nome da imagem").foregroundColor(StudioDusk.faint))
                        .textFieldStyle(.plain).font(metrics.font(14, weight: .semibold)).foregroundStyle(StudioDusk.ink)
                        .focused($renameFocused)
                        .onSubmit(commitRename)
                        .onExitCommand { isRenaming = false }
                        .frame(minWidth: 160)
                        .accessibilityLabel("Nome da imagem")
                } else {
                    Text(state.selectedTitle).font(metrics.font(14, weight: .semibold)).foregroundStyle(StudioDusk.ink).lineLimit(1)
                }
                Text(meta).font(metrics.font(11.5)).foregroundStyle(StudioDusk.faint).lineLimit(1)
            }
            if state.isSelectedFavorite {
                Image(systemName: "star.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(StudioDusk.star)
                    .accessibilityLabel("Favorita")
            }
        }
        .padding(.horizontal, 14).frame(height: 48)
        .studioGlass(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { if !isRenaming { startRename() } }
        .miniBoxTooltip(isRenaming ? "Enter salva, Esc cancela" : "Clique para renomear", edge: .bottom)
        .layoutPriority(-1)
    }

    static func engineName(_ version: ImageStudioVersion) -> String? {
        if version.modelDisplayName == ImageStudioVersion.localModelName { return "Estúdio" }
        guard version.provider != nil || !version.isOriginal else { return nil }
        let model = MiniBoxImageModel.catalog.first { $0.displayName == version.modelDisplayName }
        return model.map(ImageStudioCatalog.dialName) ?? version.modelDisplayName
    }

    /// Undo and redo. ⌘Z and ⇧⌘Z come through the key catcher, so a focused text field keeps its own undo.
    private var historyButtons: some View {
        HStack(spacing: 4) {
            StudioToolButton(symbol: "arrow.uturn.backward", name: "Desfazer", shortcut: "⌘Z", tooltipSide: .bottom) { state.undo() }
                .disabled(!state.pro.canUndo)
            StudioToolButton(symbol: "arrow.uturn.forward", name: "Refazer", shortcut: "⇧⌘Z", tooltipSide: .bottom) { state.redo() }
                .disabled(!state.pro.canRedo)
        }
    }

    private func startRename() {
        guard state.selectedVersion != nil else { return }
        renameText = state.selectedTitle
        isRenaming = true
        DispatchQueue.main.async { renameFocused = true }
    }

    private func commitRename() {
        state.renameSelected(renameText)
        isRenaming = false
    }

    /// Zoom from the keyboard, whether or not the pill shows.
    private var zoomKeys: some View {
        ZStack {
            Button("Aumentar") { state.zoomIn() }.keyboardShortcut("=", modifiers: .command)
            Button("Aumentar ") { state.zoomIn() }.keyboardShortcut("+", modifiers: .command)
            Button("Diminuir") { state.zoomOut() }.keyboardShortcut("-", modifiers: .command)
            Button("Ajustar à tela") { state.zoomToFit() }.keyboardShortcut("0", modifiers: .command)
        }
        .buttonStyle(.plain)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private var zoomPill: some View {
        HStack(spacing: 0) {
            Button { state.zoomOut() } label: { Image(systemName: "minus").frame(width: 30, height: 30).contentShape(Rectangle()) }
                .miniBoxIconLabel(name: "Diminuir", shortcut: "⌘−", side: .bottom)
            Button { state.zoomToFit() } label: {
                Text("\(Int((state.zoom * 100).rounded()))%").font(.system(size: 12.5, weight: .semibold, design: .rounded)).monospacedDigit()
                    .frame(minWidth: 44, minHeight: 30).contentShape(Rectangle())
            }
            .miniBoxTooltip("Ajustar à tela", edge: .bottom)
            Button { state.zoomIn() } label: { Image(systemName: "plus").frame(width: 30, height: 30).contentShape(Rectangle()) }
                .miniBoxIconLabel(name: "Aumentar", shortcut: "⌘=", side: .bottom)
        }
        .buttonStyle(.plain)
        .font(.system(size: 12.5, weight: .bold))
        .foregroundStyle(StudioDusk.muted)
        .padding(.horizontal, 4).frame(height: 38)
        .studioGlass(Capsule(style: .circular))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zoom \(Int((state.zoom * 100).rounded()))%")
    }

    /// The seven aspects in one glass capsule that hugs them.
    private var cropAspects: some View {
        let chips = HStack(spacing: 4) {
            ForEach(ImageStudioCropAspect.allCases) { aspect in
                StudioChip(title: aspect.title, isOn: state.cropAspect == aspect, height: 30) {
                    withAnimation(StudioDusk.motion(reduceMotion)) { state.setCropAspect(aspect) }
                }
            }
        }
        .padding(4)
        return ViewThatFits(in: .horizontal) {
            chips
            ScrollView(.horizontal, showsIndicators: false) { chips }
        }
        .fixedSize(horizontal: false, vertical: true)
        .studioGlass(Capsule(style: .circular))
        .clipShape(Capsule(style: .circular))
    }

    private func cropBar(compact: Bool) -> some View {
        HStack(spacing: 10) {
            // A narrow canvas shows the aspects where the prompt bar was, so all seven stay in view.
            if compact {
                Text("Recortar").font(metrics.font(15, weight: .semibold)).foregroundStyle(StudioDusk.ink).lineLimit(1)
            } else {
                cropAspects.layoutPriority(-1)
            }
            Spacer(minLength: 0)
            // A narrow canvas keeps all seven aspects in view: Cancelar and Aplicar become round icons.
            if compact {
                StudioToolButton(symbol: "xmark", name: "Cancelar", shortcut: "Esc", tooltipSide: .bottom) {
                    withAnimation(StudioDusk.motion(reduceMotion)) { state.cancelCrop() }
                }
                .keyboardShortcut(.cancelAction)
                Button { applyCrop() } label: { Image(systemName: "checkmark").font(metrics.iconFont(13, weight: .bold)) }
                    .buttonStyle(.miniBoxPrimary).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.isApplyingEdit)
                    .miniBoxIconLabel(name: "Aplicar", shortcut: "Enter", side: .bottom)
            } else {
                Button("Cancelar") { withAnimation(StudioDusk.motion(reduceMotion)) { state.cancelCrop() } }
                    .buttonStyle(.miniBoxSecondary).controlSize(.large)
                    .keyboardShortcut(.cancelAction)
                Button("Aplicar") { applyCrop() }
                    .buttonStyle(.miniBoxPrimary).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.isApplyingEdit)
            }
        }
    }

    private func applyCrop() {
        guard let rect = state.cropRect else { return }
        Task { await state.applyLocalEdit(.crop(rect)) }
    }

    // MARK: Tool rail

    private func toolRail(height: CGFloat) -> some View {
        let rail = VStack(spacing: 6) {
            StudioToolButton(symbol: "crop", name: "Recortar", shortcut: "⌘K", isOn: state.cropRect != nil) {
                withAnimation(StudioDusk.motion(reduceMotion)) { state.selectTool(state.cropRect == nil ? .crop : .select) }
            }
            .keyboardShortcut("k", modifiers: [.command])
            StudioToolButton(symbol: "rotate.right", name: "Girar 90°", shortcut: "⌘R") { run(.rotate(clockwise: true)) }
                .keyboardShortcut("r", modifiers: [.command])
            StudioToolButton(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", name: "Espelhar",
                             isOn: pop == .flip) { toggle(.flip) }
                .popover(isPresented: popBinding(.flip), arrowEdge: .leading) { flipPopover }
            StudioToolButton(symbol: "arrow.up.left.and.arrow.down.right", name: "Redimensionar", isOn: pop == .resize) {
                resizeWidthText = state.selectedVersion.flatMap { ChatImageStudioState.pixelSize(of: $0.imageData) }
                    .map { String(Int($0.width)) } ?? ""
                toggle(.resize)
            }
            .popover(isPresented: popBinding(.resize), arrowEdge: .leading) { resizePopover }
            StudioToolButton(symbol: state.isMaskBrushActive ? "paintbrush.pointed.fill" : "paintbrush.pointed",
                             name: "Máscara: pinte a área que a IA muda", isOn: state.isMaskBrushActive, tint: StudioDusk.coral) {
                withAnimation(StudioDusk.motion(reduceMotion)) {
                    state.cropRect = nil
                    state.selectTool(state.isMaskBrushActive ? .select : .brush)
                }
            }
            railDivider
            StudioToolButton(symbol: state.isSelectedFavorite ? "star.fill" : "star", name: state.isSelectedFavorite ? "Tirar das favoritas" : "Favoritar",
                             isOn: state.isSelectedFavorite, tint: StudioDusk.star) { state.toggleFavorite() }
            StudioToolButton(symbol: "pencil", name: "Renomear", isOn: isRenaming) { startRename() }
            StudioToolButton(symbol: "plus.square.on.square", name: "Duplicar como nova versão", shortcut: "⌘D") { run(.duplicate) }
                .keyboardShortcut("d", modifiers: [.command])
            railDivider
            StudioToolButton(symbol: "doc.on.doc", name: "Copiar a imagem") { state.copyCurrentToClipboard() }
            StudioToolButton(symbol: "square.and.arrow.up", name: "Salvar e exportar", shortcut: "⌘E", isOn: pop == .export) { toggle(.export) }
                .keyboardShortcut("e", modifiers: [.command])
                .popover(isPresented: popBinding(.export), arrowEdge: .leading) { exportPopover }
            StudioToolButton(symbol: "folder", name: "Mostrar no Finder") { state.revealSelectedInFinder() }
                .disabled(state.library == nil)
            railDivider
            StudioToolButton(symbol: "trash", name: "Apagar", shortcut: "⌘⌫", tint: StudioDusk.danger) {
                withAnimation(StudioDusk.motion(reduceMotion)) { state.deleteSelected() }
            }
            .keyboardShortcut(promptFocused || isRenaming ? nil : KeyboardShortcut(.delete, modifiers: [.command]))
        }
        .padding(.vertical, 8)
        .frame(width: ImageStudioCanvasLayout.railWidth)
        // The rail hugs its buttons; only a short window makes it scroll.
        return ViewThatFits(in: .vertical) {
            rail
            ScrollView(.vertical, showsIndicators: false) { rail }.frame(height: height)
        }
            .studioGlass(Capsule(style: .circular))
            .environment(\.isEnabled, !state.isApplyingEdit)
    }

    private var railDivider: some View {
        Rectangle().fill(StudioDusk.hairline).frame(width: 24, height: 1).padding(.vertical, 3)
    }

    private func run(_ edit: ImageStudioLocalEdit) {
        pop = nil
        Task { await state.applyLocalEdit(edit) }
    }

    private func toggle(_ kind: Pop) { pop = pop == kind ? nil : kind }

    private func popBinding(_ kind: Pop) -> Binding<Bool> {
        Binding(get: { pop == kind }, set: { if !$0, pop == kind { pop = nil } })
    }

    private var flipPopover: some View {
        StudioPopover(title: "Espelhar", width: 230) {
            StudioOptionRow(title: "Na horizontal", detail: "Esquerda vira direita", isOn: false) { run(.flip(horizontal: true)) }
            StudioOptionRow(title: "Na vertical", detail: "Cima vira baixo", isOn: false) { run(.flip(horizontal: false)) }
            StudioOptionRow(title: "Girar 90° à esquerda", isOn: false) { run(.rotate(clockwise: false)) }
        }
    }

    private var resizePopover: some View {
        let size = state.selectedVersion.flatMap { ChatImageStudioState.pixelSize(of: $0.imageData) } ?? CGSize(width: 1, height: 1)
        let ratio = size.height / max(1, size.width)
        return StudioPopover(title: "Redimensionar · \(Int(size.width))×\(Int(size.height))", width: 280) {
            HStack(spacing: 6) {
                ForEach([0.5, 2.0], id: \.self) { factor in
                    StudioChip(title: factor < 1 ? "50%" : "200%", isOn: false) {
                        run(.resize(CGSize(width: (size.width * factor).rounded(), height: (size.height * factor).rounded())))
                    }
                }
                ForEach([1024.0, 2048.0], id: \.self) { width in
                    StudioChip(title: "\(Int(width)) px", isOn: false) {
                        run(.resize(CGSize(width: width, height: (width * ratio).rounded())))
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("", text: $resizeWidthText, prompt: Text("Largura").foregroundColor(StudioDusk.faint))
                    .textFieldStyle(.plain).font(.system(size: 12.5, weight: .medium)).monospacedDigit().foregroundStyle(StudioDusk.ink)
                    .padding(.horizontal, 12).frame(width: 96, height: 32)
                    .background(Capsule(style: .circular).fill(StudioDusk.inset))
                    .overlay(Capsule(style: .circular).strokeBorder(StudioDusk.hairline, lineWidth: 0.75))
                    .accessibilityLabel("Largura em pixels")
                let width = Double(resizeWidthText.filter(\.isNumber)) ?? 0
                Text(width > 0 ? "× \(Int((width * ratio).rounded())) px" : "px").font(.system(size: 12)).foregroundStyle(StudioDusk.muted)
                Spacer(minLength: 0)
                Button("Aplicar") { run(.resize(CGSize(width: width, height: (width * ratio).rounded()))) }
                    .buttonStyle(.miniBoxPrimary).controlSize(.large)
                    .disabled(width < 1 || width > 16_384)
            }
        }
    }

    private var exportPopover: some View {
        StudioPopover(title: "Salvar e exportar", width: 300) {
            Text("Formato").font(.system(size: 11, weight: .medium)).foregroundStyle(StudioDusk.faint)
            HStack(spacing: 6) {
                ForEach(ImageStudioExportFormat.allCases) { format in
                    StudioChip(title: format.title, isOn: state.exportFormat == format) { state.exportFormat = format }
                }
            }
            Text("Tamanho").font(.system(size: 11, weight: .medium)).foregroundStyle(StudioDusk.faint)
            HStack(spacing: 6) {
                ForEach(ImageStudioExportScale.allCases) { scale in
                    StudioChip(title: scale.title, isOn: state.exportScale == scale) { state.exportScale = scale }
                        .miniBoxTooltip(scale.detail)
                }
            }
            HStack(spacing: 8) {
                Button("Salvar como…") { saveAs() }.buttonStyle(.miniBoxSecondary).controlSize(.large)
                Spacer(minLength: 0)
                Button("Salvar") {
                    pop = nil
                    state.exportSelected()
                }
                .buttonStyle(.miniBoxPrimary).controlSize(.large)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
            Divider().overlay(StudioDusk.hairline)
            HStack(spacing: 6) {
                if let version = state.selectedVersion {
                    StudioToolButton(symbol: "rectangle.portrait.and.arrow.right", name: "Destacar na mesa", tooltipSide: .bottom, size: 32) {
                        version.showOnDesktop(scale: metrics)
                    }
                }
                StudioToolButton(symbol: "pin", name: "Fixar na tela", tooltipSide: .bottom, size: 32) { state.pinCurrentToScreen() }
                StudioToolButton(symbol: "dot.radiowaves.left.and.right", name: "Mandar ao Radar", tooltipSide: .bottom, size: 32) {
                    state.sendCurrentToRadar()
                }
            }
        }
    }

    private func saveAs() {
        pop = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [state.exportFormat.utType]
        panel.nameFieldStringValue = ImageStudioLibrary.sanitize(state.selectedTitle) + "." + state.exportFormat.fileExtension
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            state.exportSelected(to: url.deletingLastPathComponent(), fileName: url.lastPathComponent)
        }
    }

    // MARK: Empty stage

    static func aspect(of item: ImageStudioLibraryItem) -> CGFloat? {
        guard item.pixelWidth > 0, item.pixelHeight > 0 else { return nil }
        return CGFloat(item.pixelWidth) / CGFloat(item.pixelHeight)
    }

    /// A picture still coming from disk: its thumbnail, softly, with a small "Abrindo…" pill.
    private func openingStage(_ library: ImageStudioLibrary, _ item: ImageStudioLibraryItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: StudioDusk.cardRadius + 2, style: .continuous)
        return StudioThumbnail(source: .library(library, item), cache: library.thumbnails)
            .blur(radius: 6, opaque: true)
            .clipShape(shape)
            .overlay(shape.strokeBorder(StudioDusk.rim, lineWidth: 0.75))
            .overlay {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(StudioDusk.ink)
                    Text("Abrindo…").font(metrics.font(12.5, weight: .semibold)).foregroundStyle(StudioDusk.ink)
                }
                .padding(.horizontal, 14).frame(height: 32).studioGlass(Capsule(style: .circular))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Abrindo \(item.title)")
    }

    private var emptyStage: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.badge.plus")
                .font(.system(size: 34, weight: .light)).foregroundStyle(StudioDusk.accent)
                .frame(width: 84, height: 84)
                .studioGlass(Circle())
                .shadow(color: StudioDusk.accent.opacity(0.35), radius: 24)
            Text("Crie uma imagem").font(metrics.font(24, weight: .medium)).foregroundStyle(StudioDusk.ink)
            Text("Descreva abaixo, solte um arquivo ou abra da Biblioteca.")
                .font(metrics.font(13.5)).foregroundStyle(StudioDusk.muted).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button("Última captura") { Task { await state.openLatestCapture() } }
                    .buttonStyle(.miniBoxSecondary).controlSize(.large)
                Button {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.image]
                    panel.allowsMultipleSelection = true
                    panel.canChooseDirectories = false
                    if panel.runModal() == .OK { state.importImages(panel.urls) }
                } label: { Text("Escolher imagem") }
                    .buttonStyle(.miniBoxSecondary).controlSize(.large)
            }
            .padding(.top, 6)
            .disabled(state.isGenerating)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { promptFocused = true }
        .onChange(of: state.pro.promptRequest) { _, request in if request != nil { promptFocused = true } }
    }

    // MARK: Progress, errors and the brush

    private var progressPill: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small).tint(StudioDusk.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(state.progressMessage ?? "Gerando…").font(metrics.font(12.5, weight: .semibold)).foregroundStyle(StudioDusk.ink).lineLimit(1)
                Text(ImageStudioCatalog.dialName(state.selectedModel)).font(metrics.font(11)).foregroundStyle(StudioDusk.faint).lineLimit(1)
            }
            Spacer(minLength: 6)
            Button("Cancelar") { state.cancel() }
                .buttonStyle(.miniBoxSecondary).controlSize(.large)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.leading, 16).padding(.trailing, 8).frame(height: 50)
        .studioGlass(Capsule(style: .circular))
    }

    private func errorPill(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StudioDusk.danger)
            Text(message).font(metrics.font(12.5)).foregroundStyle(StudioDusk.ink).lineLimit(1)
                .miniBoxTooltip(message, edge: .bottom)
            Spacer(minLength: 4)
            if state.providerNeedingKey != nil {
                Button("Conectar", action: onConfigure).buttonStyle(.miniBoxPrimary).controlSize(.large)
            }
            StudioToolButton(symbol: "xmark", name: "Fechar o aviso", tooltipSide: .bottom, size: 30) {
                state.dismissError()
                state.library?.lastError = nil
            }
        }
        .padding(.leading, 16).padding(.trailing, 8).frame(height: 46)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(red: 0.20, green: 0.09, blue: 0.13).opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(StudioDusk.danger.opacity(0.45), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }

    private var brushRow: some View {
        HStack(spacing: 10) {
            Circle().fill(StudioDusk.coral).frame(width: 8, height: 8).shadow(color: StudioDusk.coral, radius: 4)
            Text("Pincel").font(metrics.font(12, weight: .medium)).foregroundStyle(StudioDusk.muted)
            Slider(value: $state.maskBrushRadius, in: 6...90).frame(width: 140).controlSize(.small).tint(StudioDusk.coral)
                .accessibilityLabel("Tamanho do pincel")
            Button("Limpar") { state.clearMask() }
                .buttonStyle(.miniBoxSecondary).controlSize(.large)
                .disabled(!state.hasMask)
        }
        .padding(.leading, 16).padding(.trailing, 8).frame(height: 44)
        .studioGlass(Capsule(style: .circular))
    }

    // MARK: Composer

    private var canSend: Bool { !state.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !state.isGenerating }

    private func composer(width: CGFloat) -> some View {
        let mode = ImageStudioCanvasLayout.composerMode(width)
        return HStack(spacing: 8) {
            voiceButton
            TextField("", text: $state.prompt, prompt: Text(promptPlaceholder).foregroundColor(StudioDusk.faint))
                .accessibilityLabel("Pedido para o Estúdio")
                .textFieldStyle(.plain).font(metrics.font(13.5)).foregroundStyle(StudioDusk.ink)
                .focused($promptFocused)
                .onSubmit(send)
                .frame(maxWidth: .infinity)
                .layoutPriority(1)
            Rectangle().fill(StudioDusk.hairline).frame(width: 1, height: 24)
            switch mode {
            case .wide:
                enginePill(title: ImageStudioCatalog.dialName(state.selectedModel), kind: .engine)
                StudioMenuPill(title: state.lens == .auto ? "Lente" : state.lens.title, name: "Lente") { toggle(.lens) }
                    .popover(isPresented: popBinding(.lens), arrowEdge: .bottom) { lensOptions }
                StudioMenuPill(title: state.light == .natural ? "Luz" : state.light.title, name: "Luz") { toggle(.light) }
                    .popover(isPresented: popBinding(.light), arrowEdge: .bottom) { lightOptions }
                StudioMenuPill(title: ImageStudioCatalog.ratioLabel(state.aspectRatio), name: "Proporção") { toggle(.ratio) }
                    .popover(isPresented: popBinding(.ratio), arrowEdge: .bottom) { ratioOptions }
            case .medium:
                enginePill(title: ImageStudioCatalog.shortName(state.selectedModel), kind: .direction)
                StudioMenuPill(title: ImageStudioCatalog.ratioLabel(state.aspectRatio), name: "Proporção") { toggle(.ratio) }
                    .popover(isPresented: popBinding(.ratio), arrowEdge: .bottom) { ratioOptions }
            case .compact:
                enginePill(title: ImageStudioCatalog.shortName(state.selectedModel), kind: .direction)
            }
            StudioToolButton(symbol: "sparkles", name: "Atalhos criativos", tooltipSide: .top, isOn: pop == .presets) { toggle(.presets) }
                .popover(isPresented: popBinding(.presets), arrowEdge: .bottom) { presetOptions }
            Button(state.selectedVersion == nil ? "Criar" : "Editar", action: send)
                .buttonStyle(.miniBoxPrimary).controlSize(.large)
                .disabled(!canSend)
                .keyboardShortcut(.return, modifiers: .command)
                .miniBoxTooltip("Criar com \(ImageStudioCatalog.dialName(state.selectedModel)) · ⌘↩")
        }
        .padding(.leading, 10).padding(.trailing, 8)
        .frame(height: ImageStudioCanvasLayout.composerHeight)
        .studioGlass(Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(promptFocused ? StudioDusk.accent.opacity(0.45) : .clear, lineWidth: 1))
    }

    private func enginePill(title: String, kind: Pop) -> some View {
        StudioMenuPill(title: title, dot: state.isConfigured(state.selectedModel.provider) ? StudioDusk.green : StudioDusk.amber,
                       name: kind == .engine ? "Motor" : "Motor, lente, luz e proporção") { toggle(kind) }
            .popover(isPresented: popBinding(kind), arrowEdge: .bottom) {
                if kind == .engine { engineOptions } else { directionOptions }
            }
    }

    private var voiceButton: some View {
        let listening = voice.state.isListening
        return Button { voice.toggleListening() } label: {
            ZStack {
                if listening {
                    PrismVoiceWaveform(level: voice.audioLevel, isListening: true).frame(width: 26, height: 18)
                } else {
                    Image(systemName: "mic").font(.system(size: 14, weight: .semibold)).foregroundStyle(StudioDusk.muted)
                }
            }
            .frame(width: 36, height: 36)
            .background(Circle().fill(listening ? StudioDusk.accent.opacity(0.24) : StudioDusk.ghost))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: listening ? "Parar o ditado" : voice.state.errorMessage ?? "Ditar o pedido")
    }

    private var engineOptions: some View {
        StudioPopover(title: "Motor", width: 300) { engineList }
    }

    private var engineList: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(ImageStudioCatalog.dialModels) { model in
                let ready = state.isConfigured(model.provider)
                HStack(spacing: 6) {
                    Circle().fill(ready ? StudioDusk.green : StudioDusk.amber).frame(width: 7, height: 7)
                    StudioOptionRow(title: ImageStudioCatalog.dialName(model), isOn: state.selectedModelID == model.id) {
                        state.selectModel(model)
                        pop = nil
                    }
                    if !ready {
                        Button("Conectar") {
                            pop = nil
                            onConfigure()
                        }
                        .buttonStyle(.miniBoxSecondary)
                    }
                }
            }
        }
    }

    private var lensOptions: some View {
        StudioPopover(title: "Lente", width: 280) {
            ForEach(ImageStudioLens.allCases) { lens in
                StudioOptionRow(title: lens.title, detail: lens.direction, isOn: state.lens == lens) { state.lens = lens; pop = nil }
            }
        }
    }

    private var lightOptions: some View {
        StudioPopover(title: "Luz", width: 280) {
            ForEach(ImageStudioLight.allCases) { light in
                StudioOptionRow(title: light.title, detail: light.direction, isOn: state.light == light) { state.light = light; pop = nil }
            }
        }
    }

    private var ratioOptions: some View {
        StudioPopover(title: "Proporção e resolução", width: 260) { ratioChips }
    }

    private var ratioChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                ForEach(ImageStudioCatalog.aspectRatios) { ratio in
                    StudioChip(title: ImageStudioCatalog.ratioLabel(ratio), isOn: ratio == state.aspectRatio) { state.aspectRatio = ratio }
                }
            }
            HStack(spacing: 5) {
                ForEach(MiniBoxImageResolution.allCases) { res in
                    let allowed = res != .ultra4K || state.selectedModel.maxResolution == .ultra4K
                    StudioChip(title: res.label, isOn: res == state.resolution) { state.resolution = res }
                        .disabled(!allowed).opacity(allowed ? 1 : 0.45)
                }
            }
        }
    }

    private var directionOptions: some View {
        StudioPopover(title: "Direção", width: 340) {
            engineList
            Divider().overlay(StudioDusk.hairline)
            Text("Lente").font(.system(size: 11, weight: .medium)).foregroundStyle(StudioDusk.faint)
            HStack(spacing: 5) {
                ForEach(ImageStudioLens.allCases) { lens in
                    StudioChip(title: lens == .anamorphic85 ? "85mm" : lens.title, isOn: state.lens == lens) { state.lens = lens }
                }
            }
            Text("Luz").font(.system(size: 11, weight: .medium)).foregroundStyle(StudioDusk.faint)
            HStack(spacing: 5) {
                ForEach(ImageStudioLight.allCases) { light in
                    StudioChip(title: light.title, isOn: state.light == light) { state.light = light }
                }
            }
            Text("Proporção").font(.system(size: 11, weight: .medium)).foregroundStyle(StudioDusk.faint)
            ratioChips
        }
    }

    private var presetOptions: some View {
        StudioPopover(title: "Atalhos criativos", width: 260) {
            ForEach(ImageStudioPreset.all) { preset in
                Button {
                    pop = nil
                    runPreset(preset)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: preset.symbol).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(preset.target == .chatHTML ? StudioDusk.green : StudioDusk.accent).frame(width: 18)
                        Text(preset.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(StudioDusk.ink)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).frame(height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(state.isGenerating || (preset.target == .image && state.selectedVersion == nil && preset.id != "cinema"))
            }
        }
    }

    private var promptPlaceholder: String {
        if state.selectedVersion == nil { return "Descreva a imagem que você quer criar…" }
        if let action = state.pro.promptRequest { return "\(action.title): o que entra no lugar? Enter faz" }
        if state.hasMask { return "Diga o que muda na área pintada" }
        if state.isMaskBrushActive { return "Pinte a área e diga o que muda" }
        return "Descreva a edição…"
    }

    private func send() {
        guard canSend else { return }
        if voice.state.isListening { voice.stopListening(commitFinal: false) }
        if let action = state.pro.promptRequest {
            state.runAIAction(action, prompt: state.prompt, session: session)
        } else {
            state.generateOrEdit(prompt: state.prompt, session: session)
        }
    }

    private func runPreset(_ preset: ImageStudioPreset) {
        switch preset.target {
        case .image: state.generateOrEdit(prompt: preset.prompt, session: session)
        case .chatHTML:
            if drawer != nil { state.revealChat() }
            onAskChat(preset.prompt, preset.title)
        }
    }

    // MARK: Chat column

    /// The conversation in its own column on the right: the canvas ends where it begins, so nothing of it covers the
    /// picture. Its left edge resizes it; the header folds it to the slim bar or closes it.
    private func drawerPanel(_ content: AnyView) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(StudioDusk.accent)
                Text("Conversa").font(metrics.font(13, weight: .semibold)).foregroundStyle(StudioDusk.ink)
                Spacer()
                StudioToolButton(symbol: "sidebar.squares.right", name: "Recolher a conversa", tooltipSide: .bottom, size: 30) {
                    withAnimation(StudioDusk.motion(reduceMotion)) { state.chatDock = .collapsed }
                }
                StudioToolButton(symbol: "xmark", name: "Fechar a conversa", shortcut: "⌃⌘C", tooltipSide: .bottom, size: 30) {
                    withAnimation(StudioDusk.motion(reduceMotion)) { state.isChatDrawerOpen = false }
                }
            }
            .padding(.horizontal, 14).frame(height: 48)
            Rectangle().fill(StudioDusk.hairline).frame(height: 1)
            Group {
                if hidesDrawerContent { Color.clear } else { content }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Whatever the conversation asks for, it stays inside its column: never over the rail or past the window.
        .clipShape(RoundedRectangle(cornerRadius: StudioDusk.panelRadius, style: .continuous))
        .studioPanel()
        .padding(.vertical, 12).padding(.trailing, 12)
    }

    /// The folded conversation: a slim bar that keeps its place on the right. One click opens it as a column, which
    /// pushes the picture over instead of covering it.
    private var chatSlimBar: some View {
        VStack(spacing: 8) {
            StudioToolButton(symbol: "bubble.left.and.text.bubble.right", name: "Abrir a conversa ao lado", tooltipSide: .leading,
                             isOn: true) {
                withAnimation(StudioDusk.motion(reduceMotion)) { state.chatDock = .expanded }
            }
            Rectangle().fill(StudioDusk.hairline).frame(width: 22, height: 1)
            StudioToolButton(symbol: "xmark", name: "Fechar a conversa", shortcut: "⌃⌘C", tooltipSide: .leading, size: 30) {
                withAnimation(StudioDusk.motion(reduceMotion)) { state.isChatDrawerOpen = false }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .frame(maxHeight: .infinity)
        .studioGlass(Capsule(style: .circular))
        .padding(.vertical, 12).padding(.trailing, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Conversa recolhida")
    }

    /// The left edge of the chat column: drag to resize, double click for the standard width.
    private func chatResizeHandle(window: CGFloat) -> some View {
        Color.clear
            .frame(width: 12)
            .contentShape(Rectangle())
            .offset(x: -6)
            .onContinuousHover { phase in
                switch phase {
                case .active: NSCursor.resizeLeftRight.set()
                case .ended: NSCursor.arrow.set()
                }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { value in
                let start = state.chatDockWidth
                liveChatWidth = ImageStudioCanvasLayout.clampChat(start - value.translation.width, window: window,
                                                                  canvasMin: ImageStudioCanvasLayout.expandedCanvasMin)
            }.onEnded { _ in
                if let width = liveChatWidth { state.chatDockWidth = width }
                liveChatWidth = nil
            })
            .onTapGesture(count: 2) { state.chatDockWidth = ImageStudioCanvasLayout.chatDefaultWidth }
            .accessibilityLabel("Largura da conversa")
    }
}

/// A slow light that crosses the picture while an engine works.
private struct GeneratingVeil: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let phase = reduceMotion ? 0.5 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4
            LinearGradient(stops: [.init(color: .clear, location: max(0, phase - 0.25)),
                                   .init(color: StudioDusk.accent.opacity(0.22), location: phase),
                                   .init(color: .clear, location: min(1, phase + 0.25))],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .background(Color.black.opacity(0.18))
        }
        .clipShape(RoundedRectangle(cornerRadius: StudioDusk.cardRadius + 2, style: .continuous))
        .allowsHitTesting(false)
    }
}

// MARK: - Regions, for layout checks

/// Where the Estúdio's parts sit on screen, by name ("rail", "header", "composer", "drawer"). Tests read it to prove
/// that nothing is drawn over the tools.
struct ImageStudioRegionsKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    func studioRegion(_ name: String) -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: ImageStudioRegionsKey.self, value: [name: proxy.frame(in: .global)])
        })
    }
}

private struct ImageStudioHidesDrawerContentKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Draws the chat drawer empty: a test compares it with the real drawer to find anything the chat paints outside it.
    var imageStudioHidesDrawerContent: Bool {
        get { self[ImageStudioHidesDrawerContentKey.self] }
        set { self[ImageStudioHidesDrawerContentKey.self] = newValue }
    }
}
