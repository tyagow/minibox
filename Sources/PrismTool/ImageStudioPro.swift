import AppKit
import CoreGraphics
import Foundation
import MiniBoxCore
import Observation

// MARK: - Tools

/// The tools of the left rail. Each has one letter, the same as in the big editors.
public enum ImageStudioTool: String, CaseIterable, Identifiable, Sendable {
    case select, magic, brush, lasso, erase, crop

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .select: "Mover"
        case .magic: "Seleção mágica"
        case .brush: "Pincel de seleção"
        case .lasso: "Laço"
        case .erase: "Borracha de seleção"
        case .crop: "Recortar"
        }
    }

    /// The tooltip line: what a click does.
    public var hint: String {
        switch self {
        case .select: "Arraste para mover a imagem ampliada"
        case .magic: "Clique num objeto: Shift soma, Option tira"
        case .brush: "Pinte o que entra na seleção"
        case .lasso: "Contorne a área: Shift soma, Option tira"
        case .erase: "Pinte o que sai da seleção"
        case .crop: "Recorte com proporções prontas"
        }
    }

    public var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .magic: "wand.and.rays"
        case .brush: "paintbrush.pointed"
        case .lasso: "lasso"
        case .erase: "eraser"
        case .crop: "crop"
        }
    }

    public var key: String {
        switch self {
        case .select: "V"
        case .magic: "M"
        case .brush: "B"
        case .lasso: "L"
        case .erase: "E"
        case .crop: "C"
        }
    }

    /// The tool of a key typed without ⌘, ⌃ or ⌥ (Shift is fine: caps lock still picks the tool).
    public static func forKey(_ characters: String) -> ImageStudioTool? {
        allCases.first { $0.key.caseInsensitiveCompare(characters) == .orderedSame }
    }

    /// The tools that paint or draw a selection.
    public var editsSelection: Bool { self == .magic || self == .brush || self == .lasso || self == .erase }
}

/// The tabs of the inspector on the right.
public enum ImageStudioInspectorTab: String, CaseIterable, Identifiable, Sendable {
    case selection, ai, adjust, layers

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .selection: "Seleção"
        case .ai: "IA"
        case .adjust: "Ajustes"
        case .layers: "Camadas"
        }
    }

    public var symbol: String {
        switch self {
        case .selection: "lasso.badge.sparkles"
        case .ai: "sparkles"
        case .adjust: "slider.horizontal.3"
        case .layers: "square.3.layers.3d"
        }
    }
}

// MARK: - History

/// What ⌘Z brings back: the versions on the canvas, the selected one, the selection and the layer settings.
public struct ImageStudioCanvasSnapshot: Equatable, Sendable {
    public var versionIDs: [UUID]
    public var selectedVersionID: UUID?
    public var mask: ImageStudioMask?
    public var hiddenLayers: Set<UUID>
    public var layerOpacity: [UUID: Double]
}

/// Undo and redo of canvas snapshots. A new change clears what could be redone.
public struct ImageStudioUndoStack: Sendable {
    public private(set) var undoSteps: [ImageStudioCanvasSnapshot] = []
    public private(set) var redoSteps: [ImageStudioCanvasSnapshot] = []
    /// Each step may hold a working mask (about 1 MB), so the stack stays short.
    public static let limit = 30

    public init() {}

    public var canUndo: Bool { !undoSteps.isEmpty }
    public var canRedo: Bool { !redoSteps.isEmpty }

    public mutating func record(_ before: ImageStudioCanvasSnapshot) {
        if undoSteps.last == before { return }
        undoSteps.append(before)
        if undoSteps.count > Self.limit { undoSteps.removeFirst(undoSteps.count - Self.limit) }
        redoSteps.removeAll()
    }

    public mutating func undo(from current: ImageStudioCanvasSnapshot) -> ImageStudioCanvasSnapshot? {
        guard let step = undoSteps.popLast() else { return nil }
        redoSteps.append(current)
        return step
    }

    public mutating func redo(from current: ImageStudioCanvasSnapshot) -> ImageStudioCanvasSnapshot? {
        guard let step = redoSteps.popLast() else { return nil }
        undoSteps.append(current)
        return step
    }

    public mutating func clear() {
        undoSteps.removeAll()
        redoSteps.removeAll()
    }
}

// MARK: - Layers

public enum ImageStudioLayers {
    /// One drawn layer: a version and how strongly it shows.
    public struct Drawn: Equatable, Sendable {
        public let id: UUID
        public let opacity: Double
    }

    /// The layers to draw, bottom first, for a chain from the original up to the selected version.
    /// A hidden layer is skipped; drawing starts at the highest visible layer that is fully opaque, since it covers the rest.
    /// The original is the base and is never hidden.
    public static func drawn(chain: [UUID], hidden: Set<UUID>, opacity: [UUID: Double]) -> [Drawn] {
        guard let base = chain.first else { return [] }
        var stack: [Drawn] = []
        for id in chain.reversed() {
            if id != base, hidden.contains(id) { continue }
            let value = id == base ? 1 : min(1, max(0, opacity[id] ?? 1))
            if value <= 0 { continue }
            stack.append(Drawn(id: id, opacity: value))
            if value >= 1 { break }
        }
        return stack.reversed()
    }
}

// MARK: - Pro state

/// The pro tools' part of the Estúdio state: the tool, the selection, the adjustments, the layers and the undo stack.
@MainActor
@Observable
public final class ImageStudioProState {
    public var tool: ImageStudioTool = .select
    public var inspectorTab: ImageStudioInspectorTab = .selection
    /// The inspector on the right; a narrow canvas starts it closed.
    public var isInspectorOpen = true

    // Selection
    public internal(set) var mask: ImageStudioMask? {
        didSet {
            guard mask != oldValue else { return }
            maskTint = mask?.alphaImage
            maskOutline = mask?.outlineImage
        }
    }
    /// The selection as an alpha image and its edge, made once per change so the canvas does not redraw them per frame.
    public private(set) var maskTint: CGImage?
    public private(set) var maskOutline: CGImage?
    public internal(set) var maskSource: ImageStudioVision.Source?
    /// True while Vision looks for an object.
    public internal(set) var isFindingSubject = false
    /// Color distance of the magic wand fallback, 0...100.
    public var tolerance: CGFloat = 28
    public var brushHardness: CGFloat = 0.75
    public var featherRadius: CGFloat = 4
    public var expandAmount: CGFloat = 4
    /// The lasso being drawn, in 0...1 image space.
    public var lassoPoints: [CGPoint] = []

    // Adjustments
    public var adjustments = ImageStudioAdjustments()
    /// The adjusted picture shown while the sliders move, made off the main thread at screen size.
    public internal(set) var adjustedPreview: CGImage?
    @ObservationIgnored var previewToken = 0

    // Layers and compare
    public internal(set) var hiddenLayers: Set<UUID> = []
    public internal(set) var layerOpacity: [UUID: Double] = [:]
    public var isSideBySide = false

    // Expand
    public var expandAspect: ImageStudioCropAspect = .sixteenNine

    // View
    /// Zoomed picture offset, moved by space-drag, the Mover tool or the scroll wheel.
    public var pan: CGSize = .zero
    public var isSpacePanning = false
    /// The AI action that runs now.
    public internal(set) var runningAction: ImageStudioAIAction?
    /// Set when an action needs words before it can run: the view focuses the composer.
    public var promptRequest: ImageStudioAIAction?

    @ObservationIgnored public internal(set) var history = ImageStudioUndoStack()
    /// Every version this canvas has shown, so a redo finds a version an undo took off.
    @ObservationIgnored var archive: [UUID: ImageStudioVersion] = [:]
    /// Bumps when the history changes, so the undo buttons follow.
    public internal(set) var historyRevision = 0

    public init() {}

    public var canUndo: Bool { _ = historyRevision; return history.canUndo }
    public var canRedo: Bool { _ = historyRevision; return history.canRedo }

    func reset() {
        mask = nil
        maskSource = nil
        lassoPoints = []
        adjustments = .identity
        adjustedPreview = nil
        hiddenLayers = []
        layerOpacity = [:]
        isSideBySide = false
        pan = .zero
        history.clear()
        archive = [:]
        historyRevision &+= 1
    }
}

// MARK: - State: history

extension ChatImageStudioState {
    func snapshot() -> ImageStudioCanvasSnapshot {
        for version in versions { pro.archive[version.id] = version }
        return ImageStudioCanvasSnapshot(versionIDs: versions.map(\.id), selectedVersionID: selectedVersionID, mask: pro.mask,
                                         hiddenLayers: pro.hiddenLayers, layerOpacity: pro.layerOpacity)
    }

    /// Saves the canvas before a change, so ⌘Z brings it back.
    func recordUndo() {
        pro.history.record(snapshot())
        pro.historyRevision &+= 1
    }

    public func undo() {
        let current = snapshot()
        guard let step = pro.history.undo(from: current) else { return }
        restore(step)
    }

    public func redo() {
        let current = snapshot()
        guard let step = pro.history.redo(from: current) else { return }
        restore(step)
    }

    private func restore(_ step: ImageStudioCanvasSnapshot) {
        versions = step.versionIDs.compactMap { pro.archive[$0] }
        selectedVersionID = step.selectedVersionID.flatMap { id in versions.contains { $0.id == id } ? id : nil } ?? versions.last?.id
        compareVersionID = nil
        if versions.count < 2 { isComparingBeforeAfter = false }
        cropRect = nil
        pro.mask = step.mask
        if step.mask == nil { pro.maskSource = nil }
        pro.hiddenLayers = step.hiddenLayers
        pro.layerOpacity = step.layerOpacity
        pro.adjustedPreview = nil
        pro.adjustments = .identity
        pro.historyRevision &+= 1
    }

    /// A deleted version leaves the canvas for good: it never comes back by ⌘Z.
    func forgetVersions(_ ids: Set<UUID>) {
        for id in ids { pro.archive[id] = nil }
        pro.history.clear()
        pro.historyRevision &+= 1
    }
}

// MARK: - State: selection

extension ChatImageStudioState {
    /// The working size of the selection for the picture on the canvas.
    var maskWorkingSize: (width: Int, height: Int)? {
        selectedVersion.flatMap { Self.pixelSize(of: $0.imageData) }.map(ImageStudioMask.workingSize(for:))
    }

    public var hasSelection: Bool { pro.mask.map { !$0.isEmpty } ?? false }

    /// "18% da imagem · Objeto (Vision)".
    public var selectionSummary: String? {
        guard let mask = pro.mask, !mask.isEmpty else { return nil }
        let share = max(1, Int((mask.coverage * 100).rounded()))
        return "\(share)% da imagem" + (pro.maskSource.map { " · \($0.title)" } ?? "")
    }

    /// Puts a new selection in, combined with the one there is, and keeps the step for ⌘Z.
    public func setSelection(_ new: ImageStudioMask, combine: ImageStudioMask.Combine, source: ImageStudioVision.Source?) {
        recordUndo()
        let merged = pro.mask.map { $0.combined(with: new, combine) } ?? (combine == .subtract ? nil : new)
        pro.mask = merged.flatMap { $0.isEmpty ? nil : $0 }
        pro.maskSource = combine == .replace ? source : pro.mask == nil ? nil : pro.maskSource
        if pro.mask != nil { pro.inspectorTab = pro.inspectorTab == .layers ? .selection : pro.inspectorTab }
    }

    /// The magic select at a point of the picture (0...1): the object Vision finds there, else similar colors.
    @discardableResult
    public func magicSelect(at point: CGPoint, combine: ImageStudioMask.Combine) -> Task<Void, Never>? {
        guard let version = selectedVersion, !pro.isFindingSubject else { return nil }
        let data = version.imageData
        let tolerance = pro.tolerance
        pro.isFindingSubject = true
        return Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { () -> ImageStudioVision.Found? in
                guard let image = ImageStudioImageOps.cgImage(from: data) else { return nil }
                return ImageStudioVision.magicSelect(image, at: Self.clampUnit(point), tolerance: tolerance * 2.55)
            }.value
            guard let self else { return }
            self.pro.isFindingSubject = false
            guard self.selectedVersion?.id == version.id, let found else { return }
            self.setSelection(found.mask, combine: combine, source: found.source)
        }
    }

    /// Selects every main object of the picture at once.
    @discardableResult
    public func selectSubject() -> Task<Void, Never>? {
        guard let version = selectedVersion, !pro.isFindingSubject else { return nil }
        let data = version.imageData
        pro.isFindingSubject = true
        return Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { () -> ImageStudioVision.Found? in
                ImageStudioImageOps.cgImage(from: data).flatMap(ImageStudioVision.subject)
            }.value
            guard let self else { return }
            self.pro.isFindingSubject = false
            guard self.selectedVersion?.id == version.id else { return }
            guard let found else {
                self.lastError = "Não achei um objeto principal nesta imagem. Use o laço ou o pincel."
                return
            }
            self.setSelection(found.mask, combine: .replace, source: found.source)
        }
    }

    /// Closes the lasso drawn so far and adds it to the selection.
    public func finishLasso(combine: ImageStudioMask.Combine) {
        defer { pro.lassoPoints = [] }
        guard pro.lassoPoints.count >= 3, let size = maskWorkingSize else { return }
        setSelection(ImageStudioMask.polygon(pro.lassoPoints, width: size.width, height: size.height), combine: combine, source: nil)
    }

    /// Turns the last brush stroke into selection: added by the brush, taken away by the eraser.
    public func commitBrushStroke(subtract: Bool) {
        guard let points = maskStrokes.last, !points.isEmpty, let size = maskWorkingSize else { return }
        let radius = maskStrokeWidths.last ?? 0.02
        removeLastMaskStroke()
        let stroke = ImageStudioMask.stroke(points, radius: radius, hardness: pro.brushHardness, width: size.width, height: size.height)
        setSelection(stroke, combine: subtract ? .subtract : (pro.mask == nil ? .replace : .add), source: nil)
    }

    public func invertSelection() {
        guard let size = maskWorkingSize else { return }
        let current = pro.mask ?? ImageStudioMask(width: size.width, height: size.height)
        recordUndo()
        pro.mask = current.inverted.isEmpty ? nil : current.inverted
    }

    public func refineSelection() { transformSelection { $0.refined() } }
    public func featherSelection() { transformSelection { [radius = pro.featherRadius] in $0.feathered(radius) } }
    public func growSelection(_ grow: Bool) { transformSelection { [amount = pro.expandAmount] in $0.expanded(by: grow ? amount : -amount) } }

    public func clearSelection() {
        guard pro.mask != nil || !maskStrokes.isEmpty else { return }
        recordUndo()
        clearMask()
    }

    private func transformSelection(_ change: (ImageStudioMask) -> ImageStudioMask) {
        guard let mask = pro.mask else { return }
        recordUndo()
        let changed = change(mask)
        pro.mask = changed.isEmpty ? nil : changed
    }

    /// The selection merged with any brush strokes still drawn, as a black and white PNG at `size`.
    func selectionPNG(size: CGSize) -> Data? {
        guard let mask = pro.mask, !mask.isEmpty else { return nil }
        return mask.pngData(size: size)
    }
}

// MARK: - State: on-device edits

extension ChatImageStudioState {
    /// Cuts the subject out with Vision: the background becomes transparent, saved as a new PNG version.
    @discardableResult
    public func removeBackground() -> Task<Void, Never>? {
        guard let base = selectedVersion, !isApplyingEdit, !pro.isFindingSubject else { return nil }
        let data = base.imageData
        isApplyingEdit = true
        progressMessage = "Removendo o fundo no Mac…"
        return Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { ImageStudioVision.removeBackground(data) }.value
            guard let self else { return }
            self.isApplyingEdit = false
            self.progressMessage = nil
            guard let result else {
                self.lastError = "Não achei um objeto principal para separar do fundo. Selecione com M ou L e use “Isolar”."
                return
            }
            guard self.versions.contains(where: { $0.id == base.id }) else { return }
            self.appendLocalVersion(imageData: result.png, title: "Remover fundo · \(result.source.title)", parentID: base.id)
        }
    }

    /// Makes the adjusted picture at screen size, off the main thread. A newer change drops an older one.
    @discardableResult
    public func refreshAdjustedPreview(maxSide: Int = 1600) -> Task<Void, Never>? {
        pro.previewToken &+= 1
        let token = pro.previewToken
        let adjustments = pro.adjustments
        guard let version = selectedVersion, !adjustments.isIdentity else {
            pro.adjustedPreview = nil
            return nil
        }
        let data = version.imageData
        return Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) { () -> ImageStudioThumbnailCache.Box? in
                guard var image = ImageStudioImageOps.cgImage(from: data) else { return nil }
                let side = max(image.width, image.height)
                if side > maxSide, let small = ImageStudioImageOps.resize(image, to: CGSize(
                    width: CGFloat(image.width) * CGFloat(maxSide) / CGFloat(side),
                    height: CGFloat(image.height) * CGFloat(maxSide) / CGFloat(side))) { image = small }
                return adjustments.apply(to: image).map(ImageStudioThumbnailCache.Box.init)
            }.value
            guard let self, self.pro.previewToken == token else { return }
            self.pro.adjustedPreview = image?.image
        }
    }

    /// Bakes the adjustments into a new version at full size.
    @discardableResult
    public func applyAdjustments() async -> ImageStudioVersion? {
        let adjustments = pro.adjustments
        guard !adjustments.isIdentity else { return nil }
        let made = await applyLocalEdit(.adjust(adjustments))
        if made != nil {
            pro.adjustments = .identity
            pro.adjustedPreview = nil
        }
        return made
    }

    public func resetAdjustments() {
        pro.adjustments = .identity
        pro.adjustedPreview = nil
    }

    /// The selection alone on a transparent background, as a new version.
    @discardableResult
    public func isolateSelection() async -> ImageStudioVersion? {
        guard let mask = pro.mask, !mask.isEmpty else { return nil }
        return await applyLocalEdit(.isolate(mask))
    }
}

// MARK: - State: layers

extension ChatImageStudioState {
    /// The versions from the original up to the selected one: each AI result is a layer over the one it came from.
    public var layerChain: [ImageStudioVersion] {
        guard let selected = selectedVersion else { return [] }
        let byID = Dictionary(versions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var chain = [selected], seen: Set<UUID> = [selected.id]
        while let parent = chain.last?.parentVersionID.flatMap({ byID[$0] }), seen.insert(parent.id).inserted { chain.append(parent) }
        return chain.reversed()
    }

    /// What the canvas draws, bottom first.
    public var drawnLayers: [(version: ImageStudioVersion, opacity: Double)] {
        let chain = layerChain
        let byID = Dictionary(chain.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ImageStudioLayers.drawn(chain: chain.map(\.id), hidden: pro.hiddenLayers, opacity: pro.layerOpacity)
            .compactMap { drawn in byID[drawn.id].map { ($0, drawn.opacity) } }
    }

    /// True when the canvas shows a mix of layers instead of the selected version alone.
    public var isLayerMix: Bool {
        let drawn = drawnLayers
        return !(drawn.count == 1 && drawn[0].version.id == selectedVersion?.id && drawn[0].opacity >= 1)
    }

    public func toggleLayer(_ id: UUID) {
        guard id != layerChain.first?.id else { return }
        recordUndo()
        if pro.hiddenLayers.contains(id) { pro.hiddenLayers.remove(id) } else { pro.hiddenLayers.insert(id) }
    }

    /// Opacity of a layer, 0...1. Call `recordUndo()` once when a drag begins.
    public func setLayerOpacity(_ id: UUID, _ value: Double) {
        pro.layerOpacity[id] = min(1, max(0, value))
    }

    /// Bakes the visible mix into one new version.
    @discardableResult
    public func flattenLayers() async -> ImageStudioVersion? {
        guard let base = selectedVersion, isLayerMix else { return nil }
        let layers = drawnLayers.map { (data: $0.version.imageData, opacity: $0.opacity) }
        let made = await Task.detached(priority: .userInitiated) { ImageStudioImageOps.composite(layers) }.value
        guard let made, versions.contains(where: { $0.id == base.id }) else { return nil }
        let version = appendLocalVersion(imageData: made, title: "Camadas mescladas", parentID: base.id)
        pro.hiddenLayers = []
        pro.layerOpacity = [:]
        return version
    }
}

// MARK: - State: AI actions

extension ChatImageStudioState {
    /// The engine that would run `action` now.
    public func route(for action: ImageStudioAIAction) -> ImageStudioAIRoute {
        ImageStudioAIRouter.route(action, selected: selectedModel, candidates: ImageStudioCatalog.dialModels,
                                  isConnected: { [store] in store.isConfigured($0) })
    }

    /// "Cobrado na sua chave Gemini · ~14 s".
    public func estimateNote(for model: MiniBoxImageModel) -> String {
        let cost = ImageStudioAIRouter.costNote(model.provider, usesHiggsfieldMCP: store.usesHiggsfieldMCP)
        let time = ImageStudioAIRouter.timeNote(seconds: timings.average(model.id))
        return [cost, time].compactMap { $0 }.joined(separator: " · ")
    }

    /// What stops `action` now, in words, or nil when it can run.
    public func blocker(for action: ImageStudioAIAction) -> String? {
        if selectedVersion == nil { return "Abra uma imagem primeiro" }
        if action.needsSelection, !hasMask { return "Selecione a área: M, L ou B" }
        if route(for: action).model == nil { return "Nenhum motor conectado faz isso" }
        return nil
    }

    /// Runs an AI action on the selected version with the engine the router picks. The result is the next version (a layer).
    @discardableResult
    public func runAIAction(_ action: ImageStudioAIAction, prompt rawPrompt: String? = nil, session: PrismCardSession? = nil) -> Task<Void, Never>? {
        guard let base = selectedVersion else {
            lastError = "Abra uma imagem primeiro."
            return nil
        }
        let text = (rawPrompt ?? prompt).trimmingCharacters(in: .whitespacesAndNewlines)
        if action.needsSelection, !hasMask {
            lastError = "Selecione a área primeiro: M seleção mágica, L laço ou B pincel."
            return nil
        }
        if action.needsPrompt, text.isEmpty {
            pro.promptRequest = action
            return nil
        }
        guard case .ready(let model) = route(for: action) else {
            if case .needsProvider(let suggested) = route(for: action) {
                providerNeedingKey = suggested.provider
                lastError = "Nenhum motor conectado faz “\(action.title)”. Conecte \(suggested.provider.shortName)."
            }
            return nil
        }
        guard let request = makeRequest(action, text: text, base: base, model: model) else {
            lastError = "Não consegui preparar a imagem para “\(action.title)”."
            return nil
        }
        pro.promptRequest = nil
        if rawPrompt == nil || rawPrompt == prompt { prompt = "" }
        pro.runningAction = action
        let label = text.isEmpty ? action.title : "\(action.title): \(text)"
        return runImageJob(request, label: label, model: model, parentID: base.id, session: session,
                           clearsSelection: action.needsSelection) { [weak self] in self?.pro.runningAction = nil }
    }

    func makeRequest(_ action: ImageStudioAIAction, text: String, base: ImageStudioVersion, model: MiniBoxImageModel) -> MiniBoxImageEditRequest? {
        let mime = MiniBoxImageGenerationEngine.detectImageMimeType(base.imageData)
        let size = Self.pixelSize(of: base.imageData) ?? .zero
        var request = MiniBoxImageEditRequest(
            prompt: action.instruction(prompt: text, light: light.direction, aspect: action == .expand ? pro.expandAspect.title : nil),
            model: model, aspectRatio: aspectRatio, resolution: min(resolution, model.maxResolution),
            sourceImageData: model.supportsEdit ? base.imageData : nil, sourceImageMimeType: model.supportsEdit ? mime : nil,
            referenceImages: model.supportsEdit ? [] : [MiniBoxImageReference(data: base.imageData, mimeType: mime)])
        switch action {
        case .replace, .erase:
            guard let mask = renderMaskPNGData(size: size) else { return nil }
            request.maskImageData = mask
            request.maskImageMimeType = "image/png"
        case .expand:
            guard let image = ImageStudioImageOps.cgImage(from: base.imageData),
                  let ratio = pro.expandAspect.ratio,
                  let canvas = ImageStudioImageOps.outpaintCanvas(image, ratio: ratio) else { return nil }
            request.sourceImageData = canvas.source
            request.sourceImageMimeType = "image/png"
            request.maskImageData = model.supportsMask ? canvas.mask : nil
            request.maskImageMimeType = model.supportsMask ? "image/png" : nil
            request.aspectRatio = MiniBoxImageAspectRatio(rawValue: pro.expandAspect.title) ?? .auto
        case .upscale:
            request.resolution = .ultra4K
            request.aspectRatio = .auto
        case .variations, .relight:
            break
        }
        return request
    }
}

private func min(_ a: MiniBoxImageResolution, _ b: MiniBoxImageResolution) -> MiniBoxImageResolution {
    let order: [MiniBoxImageResolution] = [.standard1K, .hd2K, .ultra4K]
    return (order.firstIndex(of: a) ?? 0) <= (order.firstIndex(of: b) ?? 0) ? a : b
}
