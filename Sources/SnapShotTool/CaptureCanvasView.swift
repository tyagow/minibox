import AppKit
import AVFoundation
import CoreGraphics
import ImageIO
import MiniBoxCore
import SwiftUI

@MainActor
public protocol CaptureCanvasDelegate: AnyObject {
    @discardableResult func canvasDidActivateSelection(_ canvas: CaptureCanvasView, stitchPreserveOthers: Bool) -> Bool
    func canvas(_ canvas: CaptureCanvasView, didChoose mode: SnapShotCaptureMode)
    func canvas(_ canvas: CaptureCanvasView, didClickWindowAt point: CGPoint)
    func canvasDidReceivePointer(_ canvas: CaptureCanvasView)
    func canvas(_ canvas: CaptureCanvasView, didRequestCopy image: CGImage, pixelSize: CGSize)
    func canvas(_ canvas: CaptureCanvasView, didRequestSave image: CGImage)
    func canvas(_ canvas: CaptureCanvasView, didRequestPin image: CGImage, screenRect: NSRect)
    func canvas(
        _ canvas: CaptureCanvasView,
        didRequestAskPrism image: CGImage,
        pixelSize: CGSize,
        initialInstruction: String?
    )
    func canvas(_ canvas: CaptureCanvasView, didSendToTicker image: CGImage)
    func canvas(_ canvas: CaptureCanvasView, didStageStitchSegment segment: CaptureStripSegment) -> Bool
    func canvasDidClearStitch(_ canvas: CaptureCanvasView)
    func canvas(_ canvas: CaptureCanvasView, didRequestStartWatch spec: WatchedRegionSpec, baseline: CGImage)
    func canvasDidCancel(_ canvas: CaptureCanvasView)
}

@MainActor
public final class CaptureCanvasView: NSView, NSTextFieldDelegate {
    private enum DragMode {
        case none
        case creatingSelection(anchor: CGPoint)
        case movingSelection(startPoint: CGPoint, initialRect: CGRect)
        case resizingSelection(handle: SelectionHandle, initialRect: CGRect)
        case drawingAnnotation(startPoint: CGPoint, filled: Bool)
        case movingAnnotation(id: UUID, lastPoint: CGPoint, snapshotBeforeMove: [Annotation])
        case relocatingElement(sourceRect: CGRect, grabOffset: CGPoint, elementLabel: String?)
    }

    public weak var delegate: CaptureCanvasDelegate?
    public let capturedDisplay: CapturedDisplay
    public var sourceAppName: String?

    public var selectionRect: CGRect? {
        didSet {
            guard selectionRect != oldValue else { return }
            previewTransform = .identity
            comparisonRect = .zero
            visionAnalyzeTask?.cancel()
            visionGuideMap = nil
            hoveredVisionElement = nil
            toolbarState.visionElementCount = 0
            studioRailState.visionElementCount = 0
            ghostCurrentRawImage = nil
            invalidateComposite()
            pickerHost?.isHidden = selectionRect != nil
            toolbarState.hasSelection = selectionRect != nil
            layoutToolbar()
            needsDisplay = true
        }
    }

    private var pickerHost: FirstMouseHostingView<CaptureModePicker>?
    private(set) var captureMode = SnapShotCaptureMode.area
    var windowCandidates: [CaptureWindowCandidate] = [] {
        didSet { needsDisplay = true }
    }

    func setCaptureMode(_ mode: SnapShotCaptureMode) {
        windowCandidates = []
        guard pickerHost == nil || captureMode != mode else { return }
        captureMode = mode
        let picker = CaptureModePicker(selection: .constant(mode), showsFloatingTooltip: false) { [weak self] mode in
            guard let self else { return }
            self.delegate?.canvas(self, didChoose: mode)
        }
        if let pickerHost {
            pickerHost.rootView = picker
        } else {
            let host = FirstMouseHostingView(rootView: picker)
            addSubview(host)
            pickerHost = host
        }
        guard let host = pickerHost else { return }
        let size = host.fittingSize
        host.frame = CGRect(x: (bounds.width - size.width) / 2, y: 36, width: size.width, height: size.height).integral
        host.isHidden = selectionRect != nil
    }

    func windowCandidate(at point: CGPoint) -> CaptureWindowCandidate? {
        let frame = capturedDisplay.screen.frame
        let global = CGPoint(x: frame.minX + point.x, y: frame.maxY - point.y)
        let quartz = CaptureWindowResolver.appKitPointToQuartz(global, primaryScreenHeight: NSScreen.screens.first?.frame.height ?? 0)
        return CaptureWindowResolver.resolveTopmostWindow(at: quartz, candidates: windowCandidates,
                                                          excludingPID: ProcessInfo.processInfo.processIdentifier)
    }

    private var hoverTarget: (rect: CGRect, title: String)? {
        guard selectionRect == nil, hasPointer, controlHost(at: currentMousePoint) == nil else { return nil }
        switch captureMode {
        case .area: return nil
        case .monitor: return (bounds, "\(capturedDisplay.screen.localizedName) · 1 clique para capturar")
        case .window:
            guard let candidate = windowCandidate(at: currentMousePoint) else { return nil }
            let screen = capturedDisplay.screen.frame
            let rect = candidate.appKitBounds
            let local = CGRect(x: rect.minX - screen.minX, y: screen.maxY - rect.maxY, width: rect.width, height: rect.height)
            return (local.intersection(bounds), candidate.displayLabel)
        }
    }

    let toolbarState = CaptureToolbarState()
    private var toolbarHostView: FirstMouseHostingView<FloatingToolbarView>?
    let studioRailState = SnapshotStudioRailState()
    private var studioHostView: FirstMouseHostingView<SnapshotStudioChatView>?
    private var studioDiscovery: Task<Void, Never>?
    private var studioProviderOptions: [SnapshotStudioProviderOption] = []
    private var studioState = SnapshotStudioState() {
        didSet {
            var previous = oldValue
            previous.showOriginalComparison = studioState.showOriginalComparison
            if previous != studioState {
                previewTransform = .identity
                invalidateComposite()
            }
        }
    }
    private(set) var liveStudioComposite: CGImage?
    private(set) var sessionGeneration = 0
    private(set) var selectionRevision = 0
    private var comparisonRect = CGRect.zero
    private var previewTransform = CGAffineTransform.identity
    private var isPeeking = false
    private let tooltipHost = TooltipHost(rootView: CaptureTooltipPill(tip: .init("")))
    private var studioTask: Task<Void, Never>?
    private struct StudioTurnSnapshot {
        let history: AnnotationHistory
        let relocations: [VisualRelocationProposal]
        let studioState: SnapshotStudioState
        let selectionRect: CGRect?
    }
    private var studioUndo: (id: UUID, checkpoint: StudioTurnSnapshot)?
    private var wideToolbarSize = CGSize.zero
    private var compactToolbarSize = CGSize.zero
    private var history = AnnotationHistory() { didSet { invalidateComposite() } }
    private var liveAnnotation: Annotation?
    private var rawFreehandPoints: [CGPoint] = []
    private var selectedAnnotationID: UUID?
    private var dragMode: DragMode = .none
    var currentMousePoint: CGPoint = .zero
    private var hoveredHandle: SelectionHandle?
    private var trackingArea: NSTrackingArea?

    // Frontier superpowers state
    private var visionGuideMap: SnapshotVisionGuideMap?
    private var visionAnalyzeTask: Task<Void, Never>?
    private var activeSnapGuides: [SnapGuideLine] = []
    private var snappedVisionElement: VisionUIElement?
    private var hoveredVisionElement: VisionUIElement?
    private var smartFeedbackMessage: (text: String, anchor: CGPoint)?
    private var smartFeedbackTask: Task<Void, Never>?
    private var holdSnapTask: Task<Void, Never>?
    private var relocations: [VisualRelocationProposal] = [] { didSet { invalidateComposite() } }
    private var liveRelocation: VisualRelocationProposal?
    private var ghostHeldByKey: Bool = false
    private var ghostReport: CaptureDiffReport?
    private var ghostCurrentRawImage: CGImage?
    private var ghostSplitFraction: CGFloat = 0.5
    private var activeProbePoint: CGPoint?
    /// Guides and instructions belong to the monitor with the pointer, not to all of them.
    var hasPointer = false {
        didSet { if hasPointer != oldValue, selectionRect == nil { needsDisplay = true } }
    }

    // Inline text editing
    private var activeTextField: NSTextField?
    private var activeTextOrigin: CGPoint?

    // Handle appearance
    private let handleSize: CGFloat = 10
    private let hoveredHandleSize: CGFloat = 14

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override var mouseDownCanMoveWindow: Bool { false }

    public init(frame: NSRect, capturedDisplay: CapturedDisplay, preselectFullScreen: Bool = false) {
        self.capturedDisplay = capturedDisplay
        super.init(frame: frame)
        setupToolbar()
        setCaptureMode(.area)
        if preselectFullScreen {
            selectFullScreen()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func invalidateComposite() {
        selectionRevision += 1
        if studioTask != nil {
            studioTask?.cancel()
            studioTask = nil
            studioRailState.isThinking = false
        }
        liveStudioComposite = nil
        studioUndo = nil
        studioRailState.invalidateTurnActions()
        needsDisplay = true
    }

    func isCurrent(_ generation: Int, _ revision: Int) -> Bool {
        generation == sessionGeneration && revision == selectionRevision
    }

    private func cancelPendingWork() {
        sessionGeneration += 1
        holdSnapTask?.cancel()
        visionAnalyzeTask?.cancel()
        smartFeedbackTask?.cancel()
        studioTask?.cancel()
        studioTask = nil
        studioRailState.voice.stopListening(commitFinal: false)
        studioRailState.isThinking = false
        studioRailState.isEditingPrompt = false
        toolbarState.hoveredTooltip = nil
        isPeeking = false
    }

    func teardown() {
        delegate = nil
        cancelPendingWork()
        studioRailState.voice.onTranscript = nil
        studioRailState.invalidateTurnActions()
        studioUndo = nil
        liveStudioComposite = nil
    }

    public func clearSelectionFromOtherDisplay() {
        cancelActiveText()
        cancelPendingWork()
        selectionRect = nil
        selectedAnnotationID = nil
        liveAnnotation = nil
        rawFreehandPoints = []
        activeSnapGuides = []
        snappedVisionElement = nil
        hoveredVisionElement = nil
        smartFeedbackMessage = nil
        relocations = []
        liveRelocation = nil
        studioState = SnapshotStudioState()
        studioRailState.messages.removeAll()
        studioRailState.draftPrompt = ""
        toolbarState.isRelocateMode = false
        studioRailState.isProviderPickerOpen = false
        ghostHeldByKey = false
        ghostReport = nil
        ghostCurrentRawImage = nil
        toolbarState.ghostActive = false
        toolbarState.isAIDeckOpen = false
        toolbarState.tickerDraft = nil
        toolbarState.hoveredTooltip = nil
        toolbarState.visionElementCount = 0
        toolbarState.probeSnapshot = nil
        activeProbePoint = nil
        history = AnnotationHistory()
        syncToolbarState()
    }

    public func updateStitchedCount(_ count: Int) {
        toolbarState.stitchedCount = count
        studioRailState.stitchedCount = count
        layoutToolbar()
        needsDisplay = true
    }

    public func captureCurrentStitchSegment() -> CaptureStripSegment? {
        guard let (image, sel) = exportSelectionImage() else { return nil }
        return CaptureStripSegment(
            image: image,
            sourceAppName: sourceAppName,
            displayName: capturedDisplay.screen.localizedName,
            capturedSizePt: sel.size
        )
    }

    public func currentSelectionScreenRect() -> NSRect? {
        guard let sel = selectionRect?.standardized, sel.width >= 2, sel.height >= 2 else { return nil }
        let screenFrame = capturedDisplay.screen.frame
        return NSRect(
            x: screenFrame.minX + sel.minX,
            y: screenFrame.maxY - sel.maxY,
            width: sel.width,
            height: sel.height
        )
    }

    public func selectFullScreen() {
        commitActiveTextIfNeeded()
        selectionRect = bounds
        delegate?.canvasDidActivateSelection(self, stitchPreserveOthers: false)
        syncToolbarState()
        scheduleVisionGuideAnalysis()
    }

    // MARK: - Toolbar Setup

    private func setupToolbar() {
        toolbarState.onSelectTool = { [weak self] tool in
            guard let self else { return }
            self.commitActiveTextIfNeeded()
            if tool != .select {
                self.selectedAnnotationID = nil
            }
            self.window?.makeFirstResponder(self)
            self.needsDisplay = true
        }
        toolbarState.onSelectColor = { [weak self] color in
            guard let self else { return }
            if let field = self.activeTextField {
                field.textColor = color.nsColor
            } else if let selectedID = self.selectedAnnotationID {
                self.history.commit { items in
                    if let idx = items.firstIndex(where: { $0.id == selectedID }) {
                        items[idx].color = color
                    }
                }
                self.syncToolbarState()
                self.needsDisplay = true
            }
            self.window?.makeFirstResponder(self)
        }
        toolbarState.onChangeStrokeWidth = { [weak self] width in
            guard let self else { return }
            if let selectedID = self.selectedAnnotationID {
                self.history.commit { items in
                    if let idx = items.firstIndex(where: { $0.id == selectedID }) {
                        items[idx].strokeWidth = width
                    }
                }
                self.syncToolbarState()
                self.needsDisplay = true
            }
            self.window?.makeFirstResponder(self)
        }
        toolbarState.onToggleFilled = { [weak self] _ in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
        toolbarState.onToggleSmartGeometry = { [weak self] enabled in
            guard let self else { return }
            self.activeSnapGuides = []
            self.snappedVisionElement = nil
            self.hoveredVisionElement = nil
            if enabled && self.visionGuideMap == nil {
                self.scheduleVisionGuideAnalysis()
            }
            self.window?.makeFirstResponder(self)
            self.needsDisplay = true
        }
        toolbarState.onToggleAIDeck = { [weak self] open in
            guard let self else { return }
            if open {
                self.refreshStudioProviders()
            } else {
                self.studioRailState.onClose?()
                return
            }
            self.layoutToolbar()
        }
        toolbarState.onLayoutInvalidated = { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async { [weak self] in
                self?.layoutToolbar()
            }
        }
        toolbarState.onAutoFrame = { [weak self] in self?.triggerAutoFrame() }
        toolbarState.onExtractStructured = { [weak self] mode in self?.triggerExtractStructured(mode: mode) }
        toolbarState.onCopyStepReview = { [weak self] in self?.triggerCopyStepReview() }
        toolbarState.onStitchAdd = { [weak self] in self?.stageCurrentSelection() }
        toolbarState.onStitchClear = { [weak self] in
            guard let self else { return }
            self.delegate?.canvasDidClearStitch(self)
            self.window?.makeFirstResponder(self)
        }
        toolbarState.onToggleGhost = { [weak self] in self?.toggleGhostOverlay(fromKeyHold: false) }
        toolbarState.onStartWatch = { [weak self] in self?.triggerStartWatch() }
        toolbarState.onStopWatch = { [weak self] in
            RegionWatcherService.shared.stopWatching()
            self?.syncToolbarState()
            ToastHUD.shared.show(title: "Vigia encerrado", symbolName: "eye.slash", accent: MiniBoxTheme.signalAmber, duration: 1.8)
            self?.window?.makeFirstResponder(self)
        }
        toolbarState.onProbeElement = { [weak self] in self?.triggerProbeElement() }
        toolbarState.onCopyProbeReport = { [weak self] in self?.triggerCopyProbeReport() }
        toolbarState.onToggleRelocateMode = { [weak self] in
            guard let self else { return }
            self.toolbarState.isRelocateMode.toggle()
            self.window?.makeFirstResponder(self)
            self.needsDisplay = true
        }
        toolbarState.onClearRelocations = { [weak self] in
            guard let self else { return }
            self.relocations.removeAll()
            self.liveRelocation = nil
            self.syncToolbarState()
            self.needsDisplay = true
            self.window?.makeFirstResponder(self)
        }
        toolbarState.onUndo = { [weak self] in self?.performUndo() }
        toolbarState.onRedo = { [weak self] in self?.performRedo() }
        toolbarState.onClear = { [weak self] in self?.clearAnnotations() }
        toolbarState.onCopy = { [weak self] in self?.triggerCopy() }
        toolbarState.onSave = { [weak self] in self?.triggerSave() }
        toolbarState.onPin = { [weak self] in self?.triggerPin() }
        toolbarState.onAskPrism = { [weak self] in self?.triggerAskPrism() }
        toolbarState.onOpenImageStudio = { [weak self] in self?.triggerOpenImageStudio() }
        toolbarState.onSendToTicker = { [weak self] in self?.triggerSendToTicker() }
        toolbarState.onCancel = { [weak self] in self?.triggerCancel() }

        let host = FirstMouseHostingView(rootView: FloatingToolbarView(state: toolbarState, compact: true))
        addSubview(host)
        // Measure both arrangements once, outside the mouse-drag path.
        compactToolbarSize = host.fittingSize
        host.rootView = FloatingToolbarView(state: toolbarState, compact: false)
        wideToolbarSize = host.fittingSize
        host.isHidden = true
        self.toolbarHostView = host

        setupStudioRail()
        tooltipHost.isHidden = true
        addSubview(tooltipHost)
        toolbarState.onHoverTooltip = { [weak self] tip in self?.showTooltip(tip) }
    }

    private func setupStudioRail() {
        studioRailState.onHoverTooltip = { [weak self] tip in
            self?.toolbarState.hoveredTooltip = tip
        }
        studioRailState.onClose = { [weak self] in
            guard let self else { return }
            self.studioRailState.voice.stopListening(commitFinal: false)
            self.studioRailState.isProviderPickerOpen = false
            self.studioRailState.isEditingPrompt = false
            self.toolbarState.isAIDeckOpen = false
            self.layoutToolbar()
            self.window?.makeFirstResponder(self)
        }
        studioRailState.onSelectProvider = { [weak self] choice, model in
            guard let self else { return }
            if let option = self.studioProviderOptions.first(where: { $0.id == choice.id }) {
                SnapshotStudioProviderCatalog.saveSelection(backend: option.backend, model: model)
            }
        }
        studioRailState.onSendPrompt = { [weak self] prompt in
            self?.runStudioPrompt(prompt)
        }
        studioRailState.onRunPreset = { [weak self] prompt in
            self?.runStudioPrompt(prompt)
        }
        studioRailState.onConfirmExport = { [weak self] in self?.performStudioExport($0) }
        studioRailState.onUndoTurn = { [weak self] messageID in
            self?.undoStudioTurn(messageID: messageID)
        }
        studioRailState.onApplyGeneratedImage = { [weak self] cgImage in
            guard let self else { return }
            let before = self.studioCheckpoint()
            self.studioState.overrideImage = cgImage
            self.studioState.showOriginalComparison = false
            self.recordStudioEdit("Imagem aplicada na captura.", before: before)
            self.syncToolbarState()
            self.needsDisplay = true
            ToastHUD.shared.show(
                title: "Imagem aplicada na captura",
                subtitle: "Copie (Enter) ou clique em Resetar para voltar à original",
                symbolName: "sparkles",
                accent: MiniBoxTheme.signalGreen,
                duration: 2.2
            )
        }
        studioRailState.onCopyArtifact = { [weak self] artifact in
            guard let self else { return }
            if let img = artifact.image {
                _ = ScreenCaptureService.copyToClipboard(img)
                ToastHUD.shared.show(title: "Imagem copiada", subtitle: artifact.title, symbolName: "doc.on.doc.fill", accent: MiniBoxTheme.signalGreen, duration: 2.0)
            } else {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(artifact.content, forType: .string)
                ToastHUD.shared.show(title: "Artefato copiado", subtitle: artifact.title, symbolName: "doc.on.clipboard.fill", accent: MiniBoxTheme.signalGreen, duration: 2.0)
            }
            _ = self
        }
        studioRailState.onPinGeneratedImage = { [weak self] cgImage in
            guard let self else { return }
            let screenRect = self.currentSelectionScreenRect() ?? NSRect(x: 160, y: 160, width: 520, height: 340)
            PinnedImageManager.shared.pin(image: cgImage, initialScreenRect: screenRect)
            ToastHUD.shared.show(title: "Imagem fixada na tela", symbolName: "pin.fill", accent: .orange, duration: 2.0)
        }
        studioRailState.onResetStudioFX = { [weak self] in
            guard let self else { return }
            let before = self.studioCheckpoint()
            self.studioState = SnapshotStudioState()
            self.recordStudioEdit("Efeitos removidos.", before: before)
            self.syncToolbarState()
            self.needsDisplay = true
            ToastHUD.shared.show(title: "Efeitos do Estúdio limpos", symbolName: "arrow.counterclockwise", accent: MiniBoxTheme.signalAmber, duration: 1.8)
        }

        // Tools tab callbacks inside Studio Rail
        studioRailState.onExtractStructured = { [weak self] mode in self?.triggerExtractStructured(mode: mode) }
        studioRailState.onCopyStepReview = { [weak self] in self?.triggerCopyStepReview() }
        studioRailState.onAutoFrame = { [weak self] in self?.triggerAutoFrame() }
        studioRailState.onStitchAdd = { [weak self] in self?.stageCurrentSelection() }
        studioRailState.onStitchClear = { [weak self] in
            guard let self else { return }
            self.delegate?.canvasDidClearStitch(self)
        }
        studioRailState.onToggleGhost = { [weak self] in self?.toggleGhostOverlay(fromKeyHold: false) }
        studioRailState.onStartWatch = { [weak self] in self?.triggerStartWatch() }
        studioRailState.onStopWatch = { [weak self] in
            RegionWatcherService.shared.stopWatching()
            self?.syncToolbarState()
            ToastHUD.shared.show(title: "Vigia encerrado", symbolName: "eye.slash", accent: MiniBoxTheme.signalAmber, duration: 1.8)
        }
        studioRailState.onProbeElement = { [weak self] in self?.triggerProbeElement() }
        studioRailState.onCopyProbeReport = { [weak self] in self?.triggerCopyProbeReport() }
        studioRailState.onToggleRelocateMode = { [weak self] in
            guard let self else { return }
            self.toolbarState.isRelocateMode.toggle()
            self.syncToolbarState()
            self.needsDisplay = true
        }
        studioRailState.onClearRelocations = { [weak self] in
            guard let self else { return }
            self.relocations.removeAll()
            self.liveRelocation = nil
            self.syncToolbarState()
            self.needsDisplay = true
        }
        studioRailState.onSendToRadar = { [weak self] in self?.triggerSendToTicker() }
        studioRailState.onOpenFullChat = { [weak self] in self?.triggerAskPrism() }

        let studioHost = FirstMouseHostingView(rootView: SnapshotStudioChatView(state: studioRailState))
        addSubview(studioHost)
        studioHost.isHidden = true
        self.studioHostView = studioHost
    }

    private func syncToolbarState() {
        toolbarState.canUndo = history.canUndo
        toolbarState.canRedo = history.canRedo
        toolbarState.annotationCount = history.items.count + relocations.count
        toolbarState.relocationCount = relocations.count
        toolbarState.stepBadgeCount = history.items.reduce(0) { count, item in
            if case .stepBadge = item.kind { return count + 1 }
            return count
        }
        toolbarState.hasGhostReference = SnapshotReferenceStore.shared.latest != nil
        toolbarState.isWatchingRegion = RegionWatcherService.shared.isWatching
        toolbarState.hasSelection = selectionRect != nil

        // Mirror live status flags into Studio Rail
        studioRailState.visionElementCount = toolbarState.visionElementCount
        studioRailState.stepBadgeCount = toolbarState.stepBadgeCount
        studioRailState.stitchedCount = toolbarState.stitchedCount
        studioRailState.relocationCount = toolbarState.relocationCount
        studioRailState.ghostActive = toolbarState.ghostActive
        studioRailState.hasGhostReference = toolbarState.hasGhostReference
        studioRailState.isWatchingRegion = toolbarState.isWatchingRegion
        studioRailState.isRelocateMode = toolbarState.isRelocateMode
        studioRailState.hasProbeSnapshot = toolbarState.probeSnapshot != nil
        studioRailState.hasStudioFX = studioState.hasActiveEffects
        studioRailState.hasGeneratedOverride = studioState.overrideImage != nil

        layoutToolbar()
    }

    private func layoutToolbar() {
        guard let host = toolbarHostView else { return }
        switch dragMode {
        case .movingSelection, .resizingSelection:
            studioHostView?.alphaValue = 0.35
            host.alphaValue = 0.35
            return
        default:
            studioHostView?.alphaValue = 1
            host.alphaValue = 1
        }
        guard let sel = selectionRect, sel.width >= 8, sel.height >= 8 else {
            host.isHidden = true
            studioHostView?.isHidden = true
            return
        }
        if case .creatingSelection = dragMode {
            host.isHidden = true
            studioHostView?.isHidden = true
            return
        }

        host.isHidden = false
        if toolbarState.tickerDraft != nil {
            if host.rootView.compact {
                host.rootView = FloatingToolbarView(state: toolbarState, compact: false)
            }
            let measured = host.fittingSize
            let size = CGSize(
                width: max(wideToolbarSize.width, measured.width),
                height: max(wideToolbarSize.height, measured.height)
            )
            host.frame = Self.toolbarFrame(size: size, selection: sel, bounds: bounds)
        } else {
            let wide = Self.toolbarFrame(size: wideToolbarSize, selection: sel, bounds: bounds)
            let compact = Self.toolbarFrame(size: compactToolbarSize, selection: sel, bounds: bounds)
            let useCompact = !bounds.contains(wide) || (wide.intersects(sel) && !compact.intersects(sel))
            if host.rootView.compact != useCompact {
                host.rootView = FloatingToolbarView(state: toolbarState, compact: useCompact)
            }
            host.frame = useCompact ? compact : wide
        }

        layoutStudioRail(selection: sel, toolbarFrame: host.frame)
    }

    private func layoutStudioRail(selection sel: CGRect, toolbarFrame: CGRect) {
        guard let studioHost = studioHostView else { return }
        guard toolbarState.isAIDeckOpen else {
            studioHost.isHidden = true
            toolbarState.hoveredTooltip = nil
            return
        }
        studioHost.isHidden = false
        var rail = Self.studioRailFrame(selection: sel, toolbar: toolbarFrame, bounds: bounds)
        let safe = bounds.insetBy(dx: 14, dy: 14)
        // On a short display shift the toolbar just enough to keep the full-height rail beside it.
        if rail.height < min(safe.height - 28, SnapshotStudioChatView.maxRailHeight),
           toolbarFrame.width + rail.width + 14 <= safe.width {
            var shifted = toolbarFrame
            shifted.origin.x = toolbarFrame.midX <= safe.midX ? safe.maxX - rail.width - 14 - shifted.width : safe.minX + rail.width + 14
            toolbarHostView?.frame = shifted
            rail = Self.studioRailFrame(selection: sel, toolbar: shifted, bounds: bounds)
        }
        studioHost.frame = rail
    }

    static func studioRailFrame(selection sel: CGRect, toolbar: CGRect, bounds: CGRect) -> CGRect {
        let safe = bounds.insetBy(dx: 14, dy: 14)
        let w = min(SnapshotStudioChatView.railWidth, safe.width)
        let h = min(safe.height - 28, SnapshotStudioChatView.maxRailHeight)
        let gap: CGFloat = 14
        let y = max(safe.minY, min(sel.midY - h / 2, safe.maxY - h))
        let avoid = toolbar.insetBy(dx: -gap, dy: -gap)
        for x in [sel.maxX + gap, sel.minX - gap - w, avoid.maxX, avoid.minX - w] {
            let frame = CGRect(x: x, y: y, width: w, height: h)
            if safe.contains(frame), !frame.intersects(avoid) { return frame }
        }
        // A centered, wide toolbar can span both edges. Dock in the larger vertical gap.
        let above = avoid.minY - safe.minY
        let below = safe.maxY - avoid.maxY
        let height = min(h, max(above, below))
        let top = above > below ? min(y, avoid.minY - height) : max(y, avoid.maxY)
        return CGRect(x: safe.maxX - w, y: top, width: w, height: height)
    }

    private func showTooltip(_ tip: CaptureHoverTooltip?) {
        guard let tip else { tooltipHost.isHidden = true; return }
        if let window { currentMousePoint = convert(window.mouseLocationOutsideOfEventStream, from: nil) }
        tooltipHost.rootView = CaptureTooltipPill(tip: tip)
        let size = tooltipHost.fittingSize
        let safe = bounds.insetBy(dx: 8, dy: 8)
        let x = min(safe.maxX - size.width, max(safe.minX, currentMousePoint.x - size.width / 2))
        let above = currentMousePoint.y - 22 - size.height
        let y = min(safe.maxY - size.height, max(safe.minY, above >= safe.minY ? above : currentMousePoint.y + 24))
        tooltipHost.frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        tooltipHost.isHidden = false
    }

    static func toolbarFrame(size: CGSize, selection: CGRect, bounds: CGRect) -> CGRect {
        let safe = bounds.insetBy(dx: 14, dy: 14)
        let gap: CGFloat = 20
        let x = max(safe.minX, min(selection.midX - size.width / 2, safe.maxX - size.width))
        let y = max(safe.minY, min(selection.midY - size.height / 2, safe.maxY - size.height))
        let candidates = [
            CGPoint(x: x, y: selection.maxY + gap),
            CGPoint(x: x, y: selection.minY - gap - size.height),
            CGPoint(x: selection.maxX + gap, y: y),
            CGPoint(x: selection.minX - gap - size.width, y: y)
        ]
        for origin in candidates {
            let frame = CGRect(origin: origin, size: size)
            if safe.contains(frame) { return frame }
        }
        // Full-screen or nearly full-screen. Leave the bottom resize handle clear.
        let bottom = min(safe.maxY, selection.maxY - gap)
        return CGRect(x: x, y: max(safe.minY, bottom - size.height), width: size.width, height: size.height)
    }

    // MARK: - Tracking Areas

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Draw the frozen display screenshot upright inside our flipped NSView
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(capturedDisplay.image, in: bounds)
        ctx.restoreGState()

        let target = hoverTarget
        // 2. Dim outside the selection or the current one-click target.
        ctx.saveGState()
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.46))
        if let sel = selectionRect?.standardized ?? target?.rect, sel.width > 0, sel.height > 0 {
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(sel)
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
        } else {
            ctx.fill(bounds)
        }
        ctx.restoreGState()

        // 3. Draw committed + live annotations + relocations + Studio FX + ghost diff clipped inside the selection
        if let sel = selectionRect?.standardized, sel.width >= 2, sel.height >= 2 {
            ctx.saveGState()
            ctx.clip(to: sel)

            let comparing = isPeeking || studioState.showOriginalComparison
            let dragging: Bool
            switch dragMode {
            case .movingSelection, .resizingSelection, .creatingSelection: dragging = true
            default: dragging = false
            }
            if !comparing && !dragging, hasStudioChanges, let image = studioComposite(for: sel) {
                // Preserve the exported aspect ratio and hide the underlying, unredacted pixels.
                ctx.setFillColor(CGColor(gray: 0.06, alpha: 1))
                ctx.fill(sel)
                let target = AVMakeRect(aspectRatio: CGSize(width: image.width, height: image.height), insideRect: sel)
                ctx.saveGState()
                ctx.translateBy(x: target.minX, y: target.maxY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(image, in: CGRect(origin: .zero, size: target.size))
                ctx.restoreGState()
                ctx.concatenate(previewTransform)
                if let selected = history.items.first(where: { $0.id == selectedAnnotationID }) {
                    ctx.setStrokeColor(NSColor.systemBlue.cgColor)
                    ctx.setLineDash(phase: 0, lengths: [5, 4])
                    ctx.stroke(selected.boundingBox, width: 1.5)
                    ctx.setLineDash(phase: 0, lengths: [])
                }
            } else if !comparing {
                for item in history.items {
                    AnnotationRenderer.draw(item, in: ctx, sourceImage: capturedDisplay.image,
                                            logicalBounds: bounds, isSelected: item.id == selectedAnnotationID)
                }
            }
            if toolbarState.ghostActive {
                drawGhostOverlay(in: sel, ctx: ctx)
            }

            if let liveAnnotation {
                AnnotationRenderer.draw(
                    liveAnnotation,
                    in: ctx,
                    sourceImage: capturedDisplay.image,
                    logicalBounds: bounds,
                    isSelected: false
                )
            }
            if let liveRelocation {
                CaptureRelocationRenderer.draw(
                    liveRelocation,
                    sourceImage: capturedDisplay.image,
                    logicalBounds: bounds,
                    in: ctx
                )
            }
            if let hovered = hoveredVisionElement, toolbarState.smartGeometryEnabled {
                drawVisionElementHighlight(hovered.rect, strong: false, in: ctx)
            }
            if let snapped = snappedVisionElement, toolbarState.smartGeometryEnabled {
                drawVisionElementHighlight(snapped.rect, strong: true, in: ctx)
            }
            if !activeSnapGuides.isEmpty {
                drawSnapGuides(activeSnapGuides, in: ctx)
            }
            ctx.restoreGState()

            drawSelectionChrome(sel, in: ctx)

            if let feedback = smartFeedbackMessage {
                drawSmartFeedbackPill(feedback.text, near: feedback.anchor, in: ctx)
            }

            if let probe = toolbarState.probeSnapshot, let pt = activeProbePoint {
                drawProbeCard(probe, near: pt, in: ctx)
            }
        } else if let target {
            drawTarget(target.rect, title: target.title, in: ctx)
        } else if hasPointer, captureMode == .area, controlHost(at: currentMousePoint) == nil {
            drawPreSelectionCrosshair(in: ctx)
        }
    }

    private func drawPreSelectionCrosshair(in ctx: CGContext) {
        // Subtle full-screen alignment guides
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 4])

        ctx.beginPath()
        ctx.move(to: CGPoint(x: currentMousePoint.x, y: 0))
        ctx.addLine(to: CGPoint(x: currentMousePoint.x, y: bounds.height))
        ctx.move(to: CGPoint(x: 0, y: currentMousePoint.y))
        ctx.addLine(to: CGPoint(x: bounds.width, y: currentMousePoint.y))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawTarget(_ rect: CGRect, title: String, in ctx: CGContext) {
        guard rect.width > 4, rect.height > 4 else { return }
        let frame = rect.insetBy(dx: 2, dy: 2)
        ctx.saveGState()
        ctx.setLineWidth(2)
        ctx.setStrokeColor(CGColor(red: 0.65, green: 0.92, blue: 1, alpha: 0.95))
        ctx.setFillColor(CGColor(red: 0.4, green: 0.8, blue: 1, alpha: 0.08))
        ctx.setShadow(offset: .zero, blur: 10, color: CGColor(red: 0.3, green: 0.8, blue: 1, alpha: 0.8))
        ctx.addPath(CGPath(roundedRect: frame, cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.drawPath(using: .fillStroke)
        ctx.restoreGState()

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let attrStr = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white, .paragraphStyle: style
        ])
        let width = min(attrStr.size().width + 28, 460, bounds.width - 24)
        let pill = CGRect(x: max(12, min(rect.midX - width / 2, bounds.width - width - 12)),
                          y: min(bounds.height - 44, max(88, rect.minY + 14)), width: width, height: 30)
        let path = CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 0.85))
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.16))
        ctx.setLineWidth(1)
        ctx.strokePath()
        ctx.restoreGState()

        attrStr.draw(in: pill.insetBy(dx: 14, dy: 6))
    }

    private func drawSelectionChrome(_ sel: CGRect, in ctx: CGContext) {
        // Accent border around selection
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 1.0, green: 0.38, blue: 0.25, alpha: 0.95))
        ctx.setLineWidth(2)
        ctx.stroke(sel)

        // 8 crisp resize handles (corners + edges) with hover highlight
        for handle in SelectionHandle.allCases {
            let pt = SelectionGeometry.point(for: handle, in: sel)
            let isHovered = (hoveredHandle == handle)
            let diameter = isHovered ? hoveredHandleSize : (handle.isCorner ? handleSize + 1 : handleSize)
            let hRect = CGRect(
                x: pt.x - diameter / 2,
                y: pt.y - diameter / 2,
                width: diameter,
                height: diameter
            )
            if isHovered {
                ctx.setFillColor(CGColor(red: 1.0, green: 0.38, blue: 0.25, alpha: 1))
                ctx.fillEllipse(in: hRect)
                ctx.setStrokeColor(CGColor.white)
                ctx.setLineWidth(2.2)
                ctx.strokeEllipse(in: hRect)
            } else {
                ctx.setFillColor(CGColor.white)
                ctx.fillEllipse(in: hRect)
                ctx.setStrokeColor(CGColor(red: 1.0, green: 0.38, blue: 0.25, alpha: 1))
                ctx.setLineWidth(1.8)
                ctx.strokeEllipse(in: hRect)
            }
        }
        ctx.restoreGState()

        // Pixel dimension badge (Retina pixels) + active Studio Frame tag
        let scale = capturedDisplay.scaleFactor
        let comparing = studioState.showOriginalComparison || isPeeking
        let preview = comparing ? nil : liveStudioComposite
        let pxW = preview?.width ?? Int((sel.width * scale).rounded())
        let pxH = preview?.height ?? Int((sel.height * scale).rounded())
        let studioTag: String = {
            guard !comparing else { return "" }
            var tags: [String] = []
            if studioState.frame.isActive {
                let ratio = studioState.frame.aspectRatio == .auto ? "" : " \(studioState.frame.aspectRatio.title)"
                tags.append("\(studioState.frame.backdrop == .none ? "Card" : studioState.frame.backdrop.title)\(ratio)")
            }
            if studioState.spotlight?.isActive == true { tags.append("Spotlight") }
            if studioState.overrideImage != nil && !studioState.showOriginalComparison { tags.append("IA Img") }
            return tags.isEmpty ? "" : "  ·  " + tags.joined(separator: " · ")
        }()
        let label = "\(pxW) × \(pxH)\(studioTag)"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let attrStr = NSAttributedString(string: label, attributes: attrs)
        let textSize = attrStr.size()
        let badgeW = textSize.width + 14
        let badgeH = textSize.height + 6
        let badgeY = sel.minY - badgeH - 8 >= 8 ? sel.minY - badgeH - 8 : sel.minY + 8
        let badgeX = max(8, min(bounds.width - badgeW - 8, sel.minX))
        let badgeRect = CGRect(x: badgeX, y: badgeY, width: badgeW, height: badgeH)
        let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: 6, cornerHeight: 6, transform: nil)

        ctx.saveGState()
        ctx.addPath(badgePath)
        ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 0.88))
        ctx.fillPath()
        ctx.restoreGState()

        attrStr.draw(at: CGPoint(x: badgeRect.minX + 7, y: badgeRect.minY + 3))
        comparisonRect = .zero
        guard hasStudioChanges else { return }
        let x = min(bounds.maxX - 124, badgeRect.maxX + 8)
        let y = x > badgeRect.maxX ? badgeY : badgeRect.maxY + 4
        comparisonRect = CGRect(x: x, y: min(bounds.maxY - 32, y), width: 116, height: 26)
        NSColor(calibratedWhite: 0.075, alpha: 0.98).setFill()
        NSBezierPath(roundedRect: comparisonRect, xRadius: 9, yRadius: 9).fill()
        for (i, label) in ["Antes", "Depois"].enumerated() {
            let rect = CGRect(x: x + 2 + CGFloat(i) * 56, y: comparisonRect.minY + 2, width: 56, height: 22)
            if comparing == (i == 0) {
                NSColor(white: 1, alpha: 0.14).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
            }
            let text = NSAttributedString(string: label, attributes: attrs)
            text.draw(at: CGPoint(x: rect.midX - text.size().width / 2, y: rect.midY - text.size().height / 2))
        }
    }

    // MARK: - Mouse Events

    private func controlHost(at point: CGPoint) -> NSView? {
        if let pickerHost, !pickerHost.isHidden, pickerHost.frame.contains(point) { return pickerHost }
        if let rail = studioHostView, !rail.isHidden, rail.frame.contains(point) { return rail }
        if let bar = toolbarHostView, !bar.isHidden, bar.frame.contains(point) { return bar }
        return nil
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if let host = controlHost(at: local) { return host.hitTest(local) ?? host }
        if let sel = selectionRect?.standardized,
           SelectionGeometry.hitTestHandle(at: local, in: sel) != nil {
            return self
        }
        return super.hitTest(point)
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func mouseEntered(with event: NSEvent) {
        currentMousePoint = convert(event.locationInWindow, from: nil)
        hasPointer = true
    }
    public override func mouseExited(with event: NSEvent) {
        hasPointer = false
        toolbarState.hoveredTooltip = nil
    }

    public override func mouseMoved(with event: NSEvent) {
        delegate?.canvasDidReceivePointer(self)
        currentMousePoint = convert(event.locationInWindow, from: nil)
        let inkPoint = currentMousePoint.applying(previewTransform.inverted())
        let newHovered: SelectionHandle?
        if let sel = selectionRect?.standardized {
            newHovered = controlHost(at: currentMousePoint) == nil ? SelectionGeometry.hitTestHandle(at: currentMousePoint, in: sel) : nil
        } else {
            newHovered = nil
        }
        if newHovered != hoveredHandle {
            hoveredHandle = newHovered
            needsDisplay = true
        }
        if toolbarState.ghostActive, let sel = selectionRect?.standardized, sel.width > 4 {
            ghostSplitFraction = max(0, min(1, (currentMousePoint.x - sel.minX) / sel.width))
            needsDisplay = true
        }
        if toolbarState.smartGeometryEnabled,
           let sel = selectionRect?.standardized,
           sel.contains(currentMousePoint),
           let guideMap = visionGuideMap {
            let showHoverAssist = toolbarState.isRelocateMode
                || toolbarState.activeTool == .highlighter
                || toolbarState.activeTool == .rectangle
                || toolbarState.activeTool == .ellipse
                || toolbarState.activeTool == .arrow
                || toolbarState.activeTool == .stepBadge
            let nextHovered: VisionUIElement? = showHoverAssist
                ? guideMap.elements
                    .filter { el in
                        if toolbarState.activeTool == .highlighter {
                            return el.kind == .textLine && el.rect.insetBy(dx: -8, dy: -6).contains(inkPoint)
                        }
                        return el.rect.insetBy(dx: -4, dy: -4).contains(inkPoint)
                    }
                    .min(by: { ($0.rect.width * $0.rect.height) < ($1.rect.width * $1.rect.height) })
                : nil
            if nextHovered != hoveredVisionElement {
                hoveredVisionElement = nextHovered
                needsDisplay = true
            }
        } else if hoveredVisionElement != nil {
            hoveredVisionElement = nil
            needsDisplay = true
        }
        updateCursor(at: currentMousePoint)
        if selectionRect == nil {
            needsDisplay = true
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard controlHost(at: pt) == nil else { return }
        toolbarState.hoveredTooltip = nil
        window?.makeFirstResponder(self)
        currentMousePoint = pt
        if comparisonRect.contains(pt), hasStudioChanges {
            studioState.showOriginalComparison = pt.x < comparisonRect.midX
            needsDisplay = true
            return
        }

        // If typing inline text, commit it before handling the next click
        if activeTextField != nil {
            commitActiveTextIfNeeded()
            return
        }

        // Resize handles take precedence over drawing tools outside the controls.
        if let sel = selectionRect?.standardized,
           let handle = SelectionGeometry.hitTestHandle(at: pt, in: sel) {
            hoveredHandle = handle
            dragMode = .resizingSelection(handle: handle, initialRect: sel)
            ResizeCursors.cursor(for: handle).set()
            needsDisplay = true
            return
        }

        // No selection yet -> start dragging a new selection rectangle (⌘ preserves & stitches selection on another monitor)
        guard let sel = selectionRect?.standardized else {
            switch captureMode {
            case .monitor: selectFullScreen(); return
            case .window: delegate?.canvas(self, didClickWindowAt: pt); return
            case .area: break
            }
            let stitch = event.modifierFlags.contains(.command)
            guard delegate?.canvasDidActivateSelection(self, stitchPreserveOthers: stitch) != false else { return }
            dragMode = .creatingSelection(anchor: pt)
            selectionRect = CGRect(origin: pt, size: .zero)
            return
        }

        // Click outside selection -> ⌘ stages current crop for Costura; otherwise start a fresh selection
        if !sel.contains(pt) {
            if event.modifierFlags.contains(.command) {
                guard stageCurrentSelection() else { return }
                dragMode = .creatingSelection(anchor: pt)
                selectionRect = CGRect(origin: pt, size: .zero)
                syncToolbarState()
                return
            }
            if history.items.isEmpty && relocations.isEmpty || event.modifierFlags.contains(.option) {
                clearSelectionFromOtherDisplay()
                dragMode = .creatingSelection(anchor: pt)
                selectionRect = CGRect(origin: pt, size: .zero)
            }
            return
        }

        if isPeeking { return }
        if studioState.showOriginalComparison {
            studioState.showOriginalComparison = false
        }
        // A frame or an override can inset the image inside the selection.
        let inkPoint = pt.applying(previewTransform.inverted())
        guard sel.contains(inkPoint) || toolbarState.activeTool == .select else { return }
        // 2j · Arraste a Correção only runs when explicitly enabled via the UI toggle
        // (never hijacks drawing on residual ⌘⇧ modifiers from the ⌘⇧X capture shortcut).
        if toolbarState.isRelocateMode {
            let grabbed = pickRelocationSourceRect(at: inkPoint, within: sel)
            let grabOffset = CGPoint(x: inkPoint.x - grabbed.rect.minX, y: inkPoint.y - grabbed.rect.minY)
            dragMode = .relocatingElement(sourceRect: grabbed.rect, grabOffset: grabOffset, elementLabel: grabbed.label)
            liveRelocation = VisualRelocationProposal(
                sourceRect: grabbed.rect,
                targetRect: grabbed.rect,
                elementLabel: grabbed.label
            )
            needsDisplay = true
            return
        }

        // Inside selection! Handle according to active tool
        switch toolbarState.activeTool {
        case .select:
            if let hit = history.items.last(where: { $0.hitTest(point: inkPoint) }) {
                selectedAnnotationID = hit.id
                dragMode = .movingAnnotation(id: hit.id, lastPoint: inkPoint, snapshotBeforeMove: history.items)
                needsDisplay = true
            } else {
                selectedAnnotationID = nil
                dragMode = .movingSelection(startPoint: pt, initialRect: sel)
                needsDisplay = true
            }

        case .stepBadge:
            let radius = max(13, toolbarState.strokeWidth * 2.8)
            let num = history.nextStepNumber
            let snappedPt: CGPoint
            if toolbarState.smartGeometryEnabled, let guideMap = visionGuideMap {
                snappedPt = guideMap.snapPoint(inkPoint, threshold: 14.0).point
            } else {
                snappedPt = inkPoint
            }
            let badge = Annotation(
                kind: .stepBadge(center: snappedPt, number: num, radius: radius),
                color: toolbarState.activeColor,
                strokeWidth: toolbarState.strokeWidth
            )
            history.commit { $0.append(badge) }
            syncToolbarState()
            needsDisplay = true

        case .text:
            beginInlineText(at: inkPoint)

        case .pen, .highlighter, .arrow, .line, .rectangle, .ellipse, .pixelate:
            selectedAnnotationID = nil
            rawFreehandPoints = [inkPoint]
            let filled = toolbarState.filledShapes || event.modifierFlags.contains(.option)
            dragMode = .drawingAnnotation(startPoint: inkPoint, filled: filled)
            liveAnnotation = makeInitialAnnotation(tool: toolbarState.activeTool, at: inkPoint, filled: filled)
            needsDisplay = true
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        currentMousePoint = convert(event.locationInWindow, from: nil)
        let pt: CGPoint
        switch dragMode {
        case .movingAnnotation, .drawingAnnotation, .relocatingElement:
            pt = currentMousePoint.applying(previewTransform.inverted())
        default:
            pt = currentMousePoint
        }

        switch dragMode {
        case .none:
            break

        case .creatingSelection(let anchor):
            selectionRect = normalizedRect(from: anchor, to: clampToBounds(pt))

        case .movingSelection(let startPoint, let initialRect):
            let dx = pt.x - startPoint.x
            let dy = pt.y - startPoint.y
            var moved = initialRect.offsetBy(dx: dx, dy: dy)
            moved.origin.x = max(0, min(bounds.width - moved.width, moved.origin.x))
            moved.origin.y = max(0, min(bounds.height - moved.height, moved.origin.y))
            selectionRect = moved

        case .resizingSelection(let handle, let initialRect):
            selectionRect = SelectionGeometry.resizedRect(
                from: initialRect,
                handle: handle,
                to: pt,
                bounds: bounds
            )
            ResizeCursors.cursor(for: handle).set()

        case .movingAnnotation(let id, let lastPoint, let snapshot):
            let dx = pt.x - lastPoint.x
            let dy = pt.y - lastPoint.y
            var updated = history.items
            if let idx = updated.firstIndex(where: { $0.id == id }) {
                updated[idx] = updated[idx].translated(dx: dx, dy: dy)
                history.replaceLive(updated)
            }
            dragMode = .movingAnnotation(id: id, lastPoint: pt, snapshotBeforeMove: snapshot)
            needsDisplay = true

        case .drawingAnnotation(let startPoint, let filled):
            let shiftHeld = event.modifierFlags.contains(.shift)
            let controlHeld = event.modifierFlags.contains(.control)
            updateLiveAnnotation(
                startPoint: startPoint,
                currentPoint: pt,
                shiftHeld: shiftHeld,
                controlHeld: controlHeld,
                filled: filled
            )
            needsDisplay = true

        case .relocatingElement(let sourceRect, let grabOffset, let elementLabel):
            var rawTarget = CGRect(
                x: pt.x - grabOffset.x,
                y: pt.y - grabOffset.y,
                width: sourceRect.width,
                height: sourceRect.height
            )
            var alignmentHint: String?
            if toolbarState.smartGeometryEnabled, !event.modifierFlags.contains(.control), let guideMap = visionGuideMap {
                let snap = guideMap.snapRect(rawTarget, threshold: 14.0)
                rawTarget = snap.rect
                activeSnapGuides = snap.guides
                snappedVisionElement = snap.snappedElement
                if !snap.guides.isEmpty {
                    alignmentHint = snap.guides.contains(where: { $0.axis == .vertical })
                        ? "Alinhar verticalmente ao elemento próximo"
                        : "Alinhar horizontalmente ao elemento próximo"
                }
            } else {
                activeSnapGuides = []
                snappedVisionElement = nil
            }
            liveRelocation = VisualRelocationProposal(
                sourceRect: sourceRect,
                targetRect: rawTarget,
                elementLabel: elementLabel,
                alignmentHint: alignmentHint
            )
            needsDisplay = true
        }
    }

    public override func mouseUp(with event: NSEvent) {
        defer {
            dragMode = .none
            holdSnapTask?.cancel()
            activeSnapGuides = []
            snappedVisionElement = nil
            rawFreehandPoints = []
            layoutToolbar()
            needsDisplay = true
        }

        switch dragMode {
        case .creatingSelection:
            ghostCurrentRawImage = nil
            if let sel = selectionRect, sel.width < 8 || sel.height < 8 {
                selectionRect = nil
            } else {
                scheduleVisionGuideAnalysis()
            }
            syncToolbarState()

        case .movingSelection, .resizingSelection:
            ghostCurrentRawImage = nil
            scheduleVisionGuideAnalysis()

        case .movingAnnotation(_, _, let snapshot):
            if history.items != snapshot {
                history.pushSnapshot(snapshot)
                syncToolbarState()
            }

        case .drawingAnnotation(_, let filled):
            let controlHeld = event.modifierFlags.contains(.control)
            if let finished = liveAnnotation, isMeaningful(finished) {
                commitSmartAnnotation(finished, rawPoints: rawFreehandPoints, filled: filled, bypassSmart: controlHeld)
                syncToolbarState()
            }
            liveAnnotation = nil

        case .relocatingElement:
            if let proposal = liveRelocation,
               hypot(proposal.deltaX, proposal.deltaY) >= 4 {
                relocations.append(proposal)
                syncToolbarState()
            }
            liveRelocation = nil

        case .none:
            break
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        guard selectionRect != nil else { return }
        let delta: CGFloat = event.scrollingDeltaY > 0 ? 1.0 : -1.0
        adjustStrokeWidth(by: delta)
    }

    // MARK: - Keyboard Shortcuts

    func handleEscape() {
        if activeTextField != nil {
            cancelActiveText()
        } else if studioRailState.voice.state.isListening || studioRailState.voice.state == .requestingPermission {
            studioRailState.voice.stopListening(commitFinal: false)
        } else if studioRailState.isProviderPickerOpen {
            studioRailState.isProviderPickerOpen = false
        } else if toolbarState.tickerDraft != nil {
            toolbarState.tickerDraft = nil
            layoutToolbar()
            window?.makeFirstResponder(self)
        } else if toolbarState.isAIDeckOpen {
            studioRailState.onClose?()
        } else if toolbarState.probeSnapshot != nil {
            toolbarState.probeSnapshot = nil
            activeProbePoint = nil
            needsDisplay = true
        } else {
            triggerCancel()
        }
    }

    public override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers ?? ""

        if event.keyCode == 53 { handleEscape(); return }

        // If the user is typing inside the Studio Rail prompt or Radar composer, let SwiftUI own keyboard events.
        if studioRailState.isEditingPrompt || toolbarState.isEditingAIPrompt || toolbarState.tickerDraft != nil {
            super.keyDown(with: event)
            return
        }

        if selectionRect == nil, flags.intersection([.command, .option, .control, .shift]).isEmpty,
           let mode = SnapShotCaptureMode.allCases.first(where: { $0.keycapHint == chars }) {
            delegate?.canvas(self, didChoose: mode)
            return
        }

        if event.keyCode == 49, flags.isEmpty, hasStudioChanges {
            isPeeking = true
            needsDisplay = true
            return
        }

        // Return / Enter -> Copy & close immediately
        if event.keyCode == 36 || event.keyCode == 76 {
            if selectionRect != nil {
                triggerCopy()
            }
            return
        }

        // Delete / Backspace -> Delete selected annotation
        if event.keyCode == 51 || event.keyCode == 117 {
            if let id = selectedAnnotationID {
                history.commit { items in
                    items.removeAll(where: { $0.id == id })
                }
                selectedAnnotationID = nil
                syncToolbarState()
                needsDisplay = true
                return
            }
        }

        // Command shortcuts
        if flags.contains(.command) {
            switch chars.lowercased() {
            case "c":
                if selectionRect != nil { triggerCopy() }
                return
            case "s":
                if selectionRect != nil { triggerSave() }
                return
            case "p":
                if selectionRect != nil { triggerPin() }
                return
            case "i":
                if selectionRect != nil { triggerAskPrism() }
                return
            case "e":
                if selectionRect != nil { triggerOpenImageStudio() }
                return
            case "a":
                selectFullScreen()
                return
            case "z":
                if flags.contains(.shift) {
                    performRedo()
                } else {
                    performUndo()
                }
                return
            default:
                break
            }
        }

        // Single-key tool & superpower shortcuts (when no modifiers)
        if flags.isEmpty || flags == .shift {
            if chars == "[" {
                adjustStrokeWidth(by: -1.5)
                return
            }
            if chars == "]" {
                adjustStrokeWidth(by: 1.5)
                return
            }
            switch chars.lowercased() {
            case "k":
                if selectionRect != nil {
                    toolbarState.isAIDeckOpen.toggle()
                    toolbarState.onToggleAIDeck?(toolbarState.isAIDeckOpen)
                }
                return
            case "f":
                if selectionRect != nil { triggerAutoFrame() }
                return
            case "d":
                if selectionRect != nil && !event.isARepeat {
                    toggleGhostOverlay(fromKeyHold: true)
                }
                return
            case "w":
                if selectionRect != nil { triggerStartWatch() }
                return
            case "x":
                if selectionRect != nil { triggerProbeElement() }
                return
            default:
                break
            }
            if let tool = AnnotationTool.from(character: chars) {
                toolbarState.isRelocateMode = false
                toolbarState.activeTool = tool
                if tool != .select {
                    selectedAnnotationID = nil
                }
                needsDisplay = true
                return
            }
        }
    }

    public override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { isPeeking = false; needsDisplay = true; return }
        let chars = event.charactersIgnoringModifiers ?? ""
        if chars.lowercased() == "d", ghostHeldByKey {
            ghostHeldByKey = false
            toolbarState.ghostActive = false
            ghostReport = nil
            toolbarState.ghostSummary = nil
            needsDisplay = true
        }
    }

    // MARK: - Inline Text Editor

    private func beginInlineText(at point: CGPoint) {
        commitActiveTextIfNeeded()

        let fontSize = max(16, toolbarState.strokeWidth * 4.2)
        let displayed = point.applying(previewTransform)
        let field = NSTextField(frame: NSRect(x: displayed.x - 4, y: displayed.y - 4, width: 260, height: fontSize + 14))
        field.isBezeled = false
        field.drawsBackground = true
        field.backgroundColor = NSColor.black.withAlphaComponent(0.55)
        field.textColor = toolbarState.activeColor.nsColor
        field.font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        field.placeholderString = "Escreva e aperte Enter"
        field.focusRingType = .none
        field.wantsLayer = true
        field.layer?.cornerRadius = 6
        field.layer?.borderWidth = 1.2
        field.layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
        field.delegate = self

        addSubview(field)
        activeTextField = field
        activeTextOrigin = point
        window?.makeFirstResponder(field)
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitActiveTextIfNeeded()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelActiveText()
            return true
        }
        return false
    }

    private func commitActiveTextIfNeeded() {
        guard let field = activeTextField, let origin = activeTextOrigin else { return }
        let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let fontSize = field.font?.pointSize ?? 18
        field.removeFromSuperview()
        activeTextField = nil
        activeTextOrigin = nil
        window?.makeFirstResponder(self)

        if !trimmed.isEmpty {
            let annotation = Annotation(
                kind: .text(origin: origin, text: trimmed, fontSize: fontSize),
                color: toolbarState.activeColor,
                strokeWidth: toolbarState.strokeWidth
            )
            history.commit { $0.append(annotation) }
            syncToolbarState()
            needsDisplay = true
        }
    }

    private func cancelActiveText() {
        activeTextField?.removeFromSuperview()
        activeTextField = nil
        activeTextOrigin = nil
        window?.makeFirstResponder(self)
    }

    // MARK: - Actions

    private func performUndo() {
        commitActiveTextIfNeeded()
        if history.undo() {
            selectedAnnotationID = nil
            syncToolbarState()
            needsDisplay = true
        }
        window?.makeFirstResponder(self)
    }

    private func performRedo() {
        commitActiveTextIfNeeded()
        if history.redo() {
            selectedAnnotationID = nil
            syncToolbarState()
            needsDisplay = true
        }
        window?.makeFirstResponder(self)
    }

    private func clearAnnotations() {
        commitActiveTextIfNeeded()
        history.clear()
        relocations.removeAll()
        liveRelocation = nil
        selectedAnnotationID = nil
        activeProbePoint = nil
        toolbarState.probeSnapshot = nil
        syncToolbarState()
        needsDisplay = true
        window?.makeFirstResponder(self)
    }

    private func adjustStrokeWidth(by delta: CGFloat) {
        let clamped = max(1.5, min(18.0, toolbarState.strokeWidth + delta))
        toolbarState.strokeWidth = clamped
    }

    private var hasStudioChanges: Bool {
        studioState.hasActiveEffects || studioState.overrideImage != nil || !relocations.isEmpty
    }

    private func studioComposite(for sel: CGRect) -> CGImage? {
        if let liveStudioComposite { return liveStudioComposite }
        // Comparison is local only. Never export or send the unredacted peek.
        var edited = studioState
        edited.showOriginalComparison = false
        liveStudioComposite = SnapshotStudioCompositor.render(
            sourceImage: capturedDisplay.image, logicalBounds: bounds, selectionRect: sel,
            annotations: history.items, relocations: relocations, state: edited
        )
        previewTransform = .identity
        if let output = liveStudioComposite, edited.frame.isActive || edited.usesOverrideImage {
            let target = AVMakeRect(aspectRatio: CGSize(width: output.width, height: output.height), insideRect: sel)
            var content = target
            if edited.frame.isActive {
                let w = edited.overrideImage.map { CGFloat($0.width) } ?? ceil(sel.width * CGFloat(capturedDisplay.image.width) / bounds.width)
                let h = edited.overrideImage.map { CGFloat($0.height) } ?? ceil(sel.height * CGFloat(capturedDisplay.image.height) / bounds.height)
                let layout = SnapshotStudioCompositor.frameLayout(edited.frame, imageSize: CGSize(width: w, height: h), pointScale: w / sel.width)
                if layout.canvasSize == CGSize(width: output.width, height: output.height) {
                    let scale = target.width / CGFloat(output.width)
                    content = layout.imageRect.applying(CGAffineTransform(scaleX: scale, y: scale))
                        .offsetBy(dx: target.minX, dy: target.minY)
                }
            }
            previewTransform = CGAffineTransform(translationX: content.minX, y: content.minY)
                .scaledBy(x: content.width / sel.width, y: content.height / sel.height)
                .translatedBy(x: -sel.minX, y: -sel.minY)
        }
        return liveStudioComposite
    }

    func exportSelectionImage() -> (CGImage, CGRect)? {
        commitActiveTextIfNeeded()
        guard let sel = selectionRect?.standardized, sel.width >= 2, sel.height >= 2,
              let rendered = studioComposite(for: sel) else { return nil }
        return (rendered, sel)
    }

    private func exportRawSelectionImage() -> (CGImage, CGRect)? {
        guard let sel = selectionRect?.standardized, sel.width >= 2, sel.height >= 2 else {
            return nil
        }
        guard let rendered = AnnotationRenderer.renderComposite(
            sourceImage: capturedDisplay.image,
            logicalBounds: bounds,
            selectionRect: sel,
            annotations: []
        ) else {
            return nil
        }
        return (rendered, sel)
    }

    private func triggerCopy() {
        guard let (image, _) = exportSelectionImage() else { return }
        delegate?.canvas(
            self,
            didRequestCopy: image,
            pixelSize: CGSize(width: image.width, height: image.height)
        )
    }

    private func triggerSave() {
        guard let (image, _) = exportSelectionImage() else { return }
        delegate?.canvas(self, didRequestSave: image)
    }

    private func triggerPin() {
        guard let (image, sel) = exportSelectionImage() else { return }
        // Convert flipped view selection rect into AppKit global screen coordinates (bottom-left origin)
        let screenFrame = capturedDisplay.screen.frame
        let screenRect = NSRect(
            x: screenFrame.minX + sel.minX,
            y: screenFrame.maxY - sel.maxY,
            width: sel.width,
            height: sel.height
        )
        delegate?.canvas(self, didRequestPin: image, screenRect: screenRect)
    }

    private var outgoingProbe: ElementProbeSnapshot? {
        guard studioState.overrideImage == nil else { return nil }
        for item in history.items {
            if case .pixelate = item.kind { return nil }
        }
        return toolbarState.probeSnapshot
    }

    /// Sends the selection, with its drawings and blurs, to the Veto Image Studio and closes the capture.
    private func triggerOpenImageStudio() {
        guard let (image, _) = exportSelectionImage() else { return }
        let instruction = toolbarState.aiInstructionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SnapShotActions.openInStudio(image, source: sourceAppName.map { "SnapShot · \($0)" } ?? "SnapShot",
                                           prompt: instruction.isEmpty ? nil : instruction) else { return }
        triggerCancel()
    }

    private func triggerAskPrism() {
        guard let (image, sel) = exportSelectionImage() else { return }
        let annotations = history.items
        let relocList = relocations
        let probe = outgoingProbe
        let sourceApp = sourceAppName

        let instructionText = toolbarState.aiInstructionText.trimmingCharacters(in: .whitespacesAndNewlines)

        // Fast path when no markup/relocation/probe/instruction needs structured OCR enrichment
        if annotations.isEmpty && relocList.isEmpty && probe == nil && instructionText.isEmpty {
            delegate?.canvas(
                self,
                didRequestAskPrism: image,
                pixelSize: CGSize(width: image.width, height: image.height),
                initialInstruction: nil
            )
            return
        }

        Task { @MainActor [weak self, generation = sessionGeneration, revision = selectionRevision] in
            guard let self else { return }
            let ocrLines = await SnapshotOCREngine.recognizeLines(
                in: image,
                logicalBounds: sel,
                selectionRect: sel,
                accurate: true
            )
            guard self.isCurrent(generation, revision) else { return }
            let instruction = self.composeRichAgentMarkdown(
                selectionRect: sel,
                annotations: annotations,
                ocrLines: ocrLines,
                relocations: relocList,
                probe: probe,
                sourceAppName: sourceApp
            ).markdown
            self.delegate?.canvas(
                self,
                didRequestAskPrism: image,
                pixelSize: CGSize(width: image.width, height: image.height),
                initialInstruction: instruction
            )
        }
    }

    private func triggerSendToTicker() {
        guard let (image, sel) = exportSelectionImage() else { return }
        let annotations = history.items
        let relocList = relocations
        let probe = outgoingProbe
        let sourceApp = sourceAppName

        if annotations.isEmpty && relocList.isEmpty && probe == nil {
            toolbarState.tickerDraft = SnapShotTickerDraft(image: image) { [weak self] in
                guard let self else { return }
                self.delegate?.canvas(self, didSendToTicker: image)
            }
            return
        }

        Task { @MainActor [weak self, generation = sessionGeneration, revision = selectionRevision] in
            guard let self else { return }
            let ocrLines = await SnapshotOCREngine.recognizeLines(
                in: image,
                logicalBounds: sel,
                selectionRect: sel,
                accurate: true
            )
            guard self.isCurrent(generation, revision) else { return }
            let composed = self.composeRichAgentMarkdown(
                selectionRect: sel,
                annotations: annotations,
                ocrLines: ocrLines,
                relocations: relocList,
                probe: probe,
                sourceAppName: sourceApp
            )
            self.toolbarState.tickerDraft = SnapShotTickerDraft(
                image: image,
                initialText: composed.markdown,
                titleOverride: composed.title
            ) { [weak self] in
                guard let self else { return }
                self.delegate?.canvas(self, didSendToTicker: image)
            }
        }
    }

    private func composeRichAgentMarkdown(
        selectionRect: CGRect,
        annotations: [Annotation],
        ocrLines: [SnapshotOCRLine],
        relocations: [VisualRelocationProposal],
        probe: ElementProbeSnapshot?,
        sourceAppName: String?
    ) -> (title: String, markdown: String) {
        let brief = SnapshotAgentActionBuilder.buildBrief(
            selectionRect: selectionRect,
            annotations: annotations,
            ocrLines: ocrLines,
            userInstruction: toolbarState.aiInstructionText,
            sourceAppName: sourceAppName,
            windowTitle: probe?.windowTitle
        )
        var sections = [brief.promptMarkdown]
        if !relocations.isEmpty {
            let relocMD = CaptureRelocationRenderer.buildAgentMarkdown(for: relocations)
            if !relocMD.isEmpty {
                sections.append("### Ajustes de posição propostos\n\(relocMD)")
            }
        }
        if let probe {
            sections.append("### Raio-X do elemento\n```text\n\(probe.formattedReportPTBR)\n```")
        }
        return (brief.title, sections.joined(separator: "\n\n"))
    }

    // MARK: - Frontier Superpowers Actions

    private func scheduleVisionGuideAnalysis() {
        visionAnalyzeTask?.cancel()
        guard let sel = selectionRect?.standardized, sel.width >= 16, sel.height >= 16 else {
            visionGuideMap = nil
            return
        }
        let image = capturedDisplay.image
        let logicalBounds = bounds
        visionAnalyzeTask = Task { @MainActor [weak self, generation = sessionGeneration] in
            let map = await SnapshotVisionGuideMap.analyze(
                cgImage: image,
                logicalBounds: logicalBounds,
                selectionRect: sel
            )
            guard !Task.isCancelled, let self, self.sessionGeneration == generation else { return }
            self.visionGuideMap = map
            self.toolbarState.visionElementCount = map.elements.count
            self.studioRailState.visionElementCount = map.elements.count
            self.layoutToolbar()
        }
    }

    private func triggerAutoFrame() {
        guard let sel = selectionRect?.standardized, sel.width >= 16, sel.height >= 16 else { return }
        let apply: @MainActor (SnapshotVisionGuideMap) -> Void = { [weak self] map in
            guard let self else { return }
            if let framed = map.smartAutoFrame(currentSelection: sel, logicalBounds: self.bounds, padding: 16.0) {
                self.selectionRect = framed.rect
                self.scheduleVisionGuideAnalysis()
                self.syncToolbarState()
                ToastHUD.shared.show(
                    title: "Auto-enquadramento aplicado",
                    subtitle: "\(framed.matchedElements) elemento\(framed.matchedElements == 1 ? "" : "s") · margem \(Int(framed.paddingApplied)) pt",
                    symbolName: "viewfinder.rectangular",
                    accent: Color(red: 0.44, green: 0.86, blue: 1.0),
                    duration: 1.8
                )
            } else {
                ToastHUD.shared.show(
                    title: "Nenhum bloco principal detectado",
                    subtitle: "Ajuste a seleção manualmente",
                    symbolName: "viewfinder.rectangular",
                    accent: MiniBoxTheme.signalAmber,
                    duration: 1.8
                )
            }
        }
        if let map = visionGuideMap {
            apply(map)
        } else {
            let image = capturedDisplay.image
            let logicalBounds = bounds
            Task { @MainActor [weak self, generation = sessionGeneration, revision = selectionRevision] in
                let map = await SnapshotVisionGuideMap.analyze(
                    cgImage: image,
                    logicalBounds: logicalBounds,
                    selectionRect: sel
                )
                guard let self, self.isCurrent(generation, revision) else { return }
                self.visionGuideMap = map
                apply(map)
            }
        }
    }

    private func triggerExtractStructured(mode: SnapshotExtractMode) {
        guard let sel = selectionRect?.standardized, sel.width >= 8, sel.height >= 8 else { return }
        guard let (image, _) = exportSelectionImage() else { return }
        Task { @MainActor [weak self, generation = sessionGeneration, revision = selectionRevision] in
            guard let self else { return }
            let result = await SnapshotStructuredExtractor.extract(
                from: image,
                logicalBounds: sel,
                selectionRect: sel,
                mode: mode
            )
            guard self.isCurrent(generation, revision) else { return }
            let cleaned = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else {
                ToastHUD.shared.show(
                    title: "Nenhum texto reconhecido",
                    symbolName: "text.magnifyingglass",
                    accent: MiniBoxTheme.signalAmber,
                    duration: 2.0
                )
                return
            }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(cleaned, forType: .string)
            self.delegate?.canvasDidCancel(self)
            ToastHUD.shared.show(
                title: "\(mode.title) copiado",
                subtitle: "\(result.lineCount) linha\(result.lineCount == 1 ? "" : "s") extraída\(result.lineCount == 1 ? "" : "s")",
                symbolName: mode.symbolName,
                accent: MiniBoxTheme.signalGreen,
                duration: 2.2
            )
        }
    }

    private func triggerCopyStepReview() {
        guard let sel = selectionRect?.standardized else { return }
        let annotations = history.items
        let hasBadges = annotations.contains {
            if case .stepBadge = $0.kind { return true }
            return false
        }
        guard hasBadges else {
            ToastHUD.shared.show(
                title: "Adicione números (N) primeiro",
                subtitle: "Marque pontos 1, 2, 3 para gerar a legenda automática",
                symbolName: "1.circle.fill",
                accent: MiniBoxTheme.signalAmber,
                duration: 2.2
            )
            return
        }
        guard let (image, _) = exportSelectionImage() else { return }
        let sourceApp = sourceAppName
        Task { @MainActor [weak self, generation = sessionGeneration, revision = selectionRevision] in
            guard let self else { return }
            let ocrLines = await SnapshotOCREngine.recognizeLines(
                in: image,
                logicalBounds: sel,
                selectionRect: sel,
                accurate: true
            )
            guard self.isCurrent(generation, revision) else { return }
            let report = SnapshotStepCalloutBuilder.buildReview(
                annotations: annotations,
                ocrLines: ocrLines,
                sourceAppName: sourceApp,
                windowTitle: self.toolbarState.probeSnapshot?.windowTitle,
                extraNote: nil
            )
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(report.markdown, forType: .string)
            ToastHUD.shared.show(
                title: "Legenda copiada",
                subtitle: report.summary,
                symbolName: "list.number",
                accent: MiniBoxTheme.signalGreen,
                duration: 2.4
            )
        }
    }

    @discardableResult
    private func stageCurrentSelection() -> Bool {
        guard let seg = captureCurrentStitchSegment(),
              delegate?.canvas(self, didStageStitchSegment: seg) == true else { return false }
        clearSelectionFromOtherDisplay()
        return true
    }

    private func toggleGhostOverlay(fromKeyHold: Bool) {
        guard let ref = SnapshotReferenceStore.shared.latest else {
            ToastHUD.shared.show(
                title: "Sem referência para Fantasma",
                subtitle: "Copie ou fixe (⌘P) um print antes para comparar",
                symbolName: "square.on.square.intersection.dashed",
                accent: MiniBoxTheme.signalAmber,
                duration: 2.2
            )
            return
        }
        if !fromKeyHold && toolbarState.ghostActive {
            toolbarState.ghostActive = false
            ghostHeldByKey = false
            ghostReport = nil
            ghostCurrentRawImage = nil
            toolbarState.ghostSummary = nil
            needsDisplay = true
            return
        }
        guard let (currentRaw, sel) = exportRawSelectionImage() else { return }
        ghostHeldByKey = fromKeyHold
        toolbarState.ghostActive = true
        ghostCurrentRawImage = currentRaw
        ghostSplitFraction = max(0, min(1, (currentMousePoint.x - sel.minX) / max(1, sel.width)))
        let report = CaptureDiffEngine.analyze(reference: ref.image, current: currentRaw)
        ghostReport = report
        toolbarState.ghostSummary = report.summaryPTBR
        needsDisplay = true
    }

    private func triggerStartWatch() {
        guard let (baseline, sel) = exportRawSelectionImage(),
              let screenRect = currentSelectionScreenRect() else { return }
        let label = sourceAppName.map { "\($0) (\(Int(sel.width))×\(Int(sel.height)))" }
            ?? "Região \(Int(sel.width))×\(Int(sel.height))"
        let spec = WatchedRegionSpec(
            displayID: capturedDisplay.displayID,
            screenRect: screenRect,
            label: label
        )
        delegate?.canvas(self, didRequestStartWatch: spec, baseline: baseline)
    }

    private func triggerProbeElement() {
        let pt = currentMousePoint
        let screenFrame = capturedDisplay.screen.frame
        let appKitPoint = CGPoint(
            x: screenFrame.minX + pt.x,
            y: screenFrame.maxY - pt.y
        )
        let quartzPt = CaptureElementProbe.quartzPoint(fromAppKit: appKitPoint)
        activeProbePoint = pt
        Task { @MainActor [weak self, generation = sessionGeneration, revision = selectionRevision] in
            guard let self else { return }
            let snapshot = await CaptureElementProbe.probe(at: quartzPt, visibleOCRText: nil)
            guard self.isCurrent(generation, revision) else { return }
            self.toolbarState.probeSnapshot = snapshot
            self.needsDisplay = true
        }
    }

    private func triggerCopyProbeReport() {
        guard let probe = toolbarState.probeSnapshot else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(probe.formattedReportPTBR, forType: .string)
        ToastHUD.shared.show(
            title: "Ficha Raio-X copiada",
            subtitle: probe.axRole ?? probe.appName ?? "Elemento inspecionado",
            symbolName: "scope",
            accent: MiniBoxTheme.signalGreen,
            duration: 2.0
        )
    }

    private func pickRelocationSourceRect(at pt: CGPoint, within sel: CGRect) -> (rect: CGRect, label: String?) {
        if let guideMap = visionGuideMap {
            let candidates = guideMap.elements
                .filter { $0.rect.insetBy(dx: -4, dy: -4).contains(pt) }
                .sorted { ($0.rect.width * $0.rect.height) < ($1.rect.width * $1.rect.height) }
            if let hit = candidates.first {
                return (hit.rect.intersection(sel), nil)
            }
        }
        let fallbackW: CGFloat = min(132, max(44, sel.width * 0.25))
        let fallbackH: CGFloat = min(40, max(28, sel.height * 0.14))
        var rect = CGRect(
            x: pt.x - fallbackW / 2,
            y: pt.y - fallbackH / 2,
            width: fallbackW,
            height: fallbackH
        )
        rect.origin.x = max(sel.minX, min(sel.maxX - rect.width, rect.origin.x))
        rect.origin.y = max(sel.minY, min(sel.maxY - rect.height, rect.origin.y))
        return (rect, nil)
    }

    private func drawSnapGuides(_ guides: [SnapGuideLine], in ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0.28, green: 0.90, blue: 0.85, alpha: 0.92))
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        for guide in guides {
            ctx.beginPath()
            switch guide.axis {
            case .vertical:
                ctx.move(to: CGPoint(x: guide.position, y: guide.spanStart))
                ctx.addLine(to: CGPoint(x: guide.position, y: guide.spanEnd))
            case .horizontal:
                ctx.move(to: CGPoint(x: guide.spanStart, y: guide.position))
                ctx.addLine(to: CGPoint(x: guide.spanEnd, y: guide.position))
            }
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private func drawVisionElementHighlight(_ rect: CGRect, strong: Bool, in ctx: CGContext) {
        ctx.saveGState()
        let path = CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.28, green: 0.90, blue: 0.85, alpha: strong ? 0.14 : 0.06))
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 0.28, green: 0.90, blue: 0.85, alpha: strong ? 0.92 : 0.45))
        ctx.setLineWidth(strong ? 1.5 : 1.0)
        if !strong {
            ctx.setLineDash(phase: 0, lengths: [3, 3])
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawSmartFeedbackPill(_ text: String, near anchor: CGPoint, in ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let sz = attrStr.size()
        let w = sz.width + 18
        let h = sz.height + 8
        let x = min(max(12, anchor.x - w / 2), bounds.width - w - 12)
        let y = min(max(12, anchor.y - h - 10), bounds.height - h - 12)
        let pill = CGRect(x: x, y: y, width: w, height: h)
        let path = CGPath(roundedRect: pill, cornerWidth: h / 2, cornerHeight: h / 2, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.06, green: 0.09, blue: 0.11, alpha: 0.94))
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 0.28, green: 0.90, blue: 0.85, alpha: 0.85))
        ctx.setLineWidth(1.1)
        ctx.strokePath()
        ctx.restoreGState()
        attrStr.draw(at: CGPoint(x: pill.minX + 9, y: pill.minY + 4))
    }

    private func flashSmartFeedback(_ text: String, near anchor: CGPoint) {
        smartFeedbackTask?.cancel()
        smartFeedbackMessage = (text, anchor)
        needsDisplay = true
        smartFeedbackTask = Task { @MainActor [weak self, generation = sessionGeneration] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled, let self, self.sessionGeneration == generation else { return }
            self.smartFeedbackMessage = nil
            self.needsDisplay = true
        }
    }

    private func drawGhostOverlay(in sel: CGRect, ctx: CGContext) {
        guard let ref = SnapshotReferenceStore.shared.latest else { return }
        let currentRaw = ghostCurrentRawImage ?? exportRawSelectionImage()?.0
        if ghostCurrentRawImage == nil { ghostCurrentRawImage = currentRaw }
        guard let currentRaw else { return }

        let splitX = sel.minX + sel.width * ghostSplitFraction
        let leftClip = CGRect(x: sel.minX, y: sel.minY, width: max(0, splitX - sel.minX), height: sel.height)
        let rightClip = CGRect(x: splitX, y: sel.minY, width: max(0, sel.maxX - splitX), height: sel.height)

        // Draw reference on left of divider, current on right — zero per-frame bitmap allocation (120fps smooth).
        ctx.saveGState()
        ctx.clip(to: leftClip)
        ctx.translateBy(x: sel.minX, y: sel.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(ref.image, in: CGRect(origin: .zero, size: sel.size))
        ctx.restoreGState()

        ctx.saveGState()
        ctx.clip(to: rightClip)
        ctx.translateBy(x: sel.minX, y: sel.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(currentRaw, in: CGRect(origin: .zero, size: sel.size))
        ctx.restoreGState()

        // Changed region contours (when compatible geometry)
        if let report = ghostReport, report.compatibleGeometry, !report.regions.isEmpty {
            ctx.saveGState()
            ctx.setStrokeColor(CGColor(red: 1.0, green: 0.75, blue: 0.28, alpha: 0.95))
            ctx.setLineWidth(1.5)
            for region in report.regions {
                let n = region.normalizedRect
                let box = CGRect(
                    x: sel.minX + n.minX * sel.width,
                    y: sel.minY + n.minY * sel.height,
                    width: n.width * sel.width,
                    height: n.height * sel.height
                )
                ctx.stroke(box)
            }
            ctx.restoreGState()
        }

        // Crisp dual-tone split curtain line
        ctx.saveGState()
        ctx.setFillColor(CGColor(red: 0.28, green: 0.88, blue: 1.0, alpha: 0.98))
        ctx.fill(CGRect(x: splitX - 1, y: sel.minY, width: 1.5, height: sel.height))
        ctx.setFillColor(CGColor(red: 1.0, green: 0.75, blue: 0.28, alpha: 0.98))
        ctx.fill(CGRect(x: splitX + 0.5, y: sel.minY, width: 1.5, height: sel.height))
        ctx.restoreGState()

        // Honest Fantasma status pill at top-center of selection
        let label = "Fantasma · \(ghostReport?.summaryPTBR ?? "Comparando")"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let attrStr = NSAttributedString(string: label, attributes: attrs)
        let sz = attrStr.size()
        let pill = CGRect(
            x: sel.midX - (sz.width + 20) / 2,
            y: sel.minY + 10,
            width: sz.width + 20,
            height: sz.height + 8
        )
        let path = CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 0.90))
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 1.0, green: 0.72, blue: 0.24, alpha: 0.65))
        ctx.setLineWidth(1)
        ctx.strokePath()
        ctx.restoreGState()
        attrStr.draw(at: CGPoint(x: pill.minX + 10, y: pill.minY + 4))
    }

    private func drawProbeCard(_ probe: ElementProbeSnapshot, near pt: CGPoint, in ctx: CGContext) {
        let text = probe.formattedReportPTBR
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let maxW: CGFloat = 340
        let bounding = attrStr.boundingRect(
            with: CGSize(width: maxW, height: 320),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let cardW = ceil(bounding.width) + 22
        let cardH = ceil(bounding.height) + 18
        let x = min(max(12, pt.x + 16), bounds.width - cardW - 12)
        let y = min(max(12, pt.y + 16), bounds.height - cardH - 12)
        let cardRect = CGRect(x: x, y: y, width: cardW, height: cardH)
        let path = CGPath(roundedRect: cardRect, cornerWidth: 10, cornerHeight: 10, transform: nil)

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 0.94))
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 0.68, green: 0.58, blue: 1.0, alpha: 0.65))
        ctx.setLineWidth(1.1)
        ctx.strokePath()

        // Crosshair dot at probed point
        let dotRect = CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8)
        ctx.setFillColor(CGColor(red: 0.68, green: 0.58, blue: 1.0, alpha: 0.95))
        ctx.fillEllipse(in: dotRect)
        ctx.restoreGState()

        attrStr.draw(in: CGRect(x: cardRect.minX + 11, y: cardRect.minY + 9, width: maxW, height: cardH - 18))
    }

    private func scheduleHoldToSnap(filled: Bool) {
        holdSnapTask?.cancel()
        guard toolbarState.smartGeometryEnabled else { return }
        holdSnapTask = Task { @MainActor [weak self, generation = sessionGeneration, revision = selectionRevision] in
            try? await Task.sleep(nanoseconds: 320_000_000)
            guard !Task.isCancelled, let self, self.isCurrent(generation, revision),
                  case .drawingAnnotation = self.dragMode,
                  var live = self.liveAnnotation,
                  case .freehand(_, let isHighlighter) = live.kind,
                  !isHighlighter,
                  let recognized = SnapshotShapeRecognizer.recognize(from: self.rawFreehandPoints, snapAngles: true) else {
                return
            }
            let (kind, label, anchor) = self.applyVisionSnap(to: recognized, filled: filled)
            live.kind = kind
            self.liveAnnotation = live
            self.flashSmartFeedback("✓ \(label) · segure Ctrl p/ livre", near: anchor)
            self.needsDisplay = true
        }
    }

    private func applyVisionSnap(
        to shape: RecognizedShape,
        filled: Bool
    ) -> (kind: AnnotationKind, label: String, anchor: CGPoint) {
        switch shape {
        case .rectangle(let rect):
            if let guideMap = visionGuideMap {
                let snap = guideMap.snapRect(rect, threshold: 14.0)
                let label = snap.snappedElement != nil ? "Retângulo alinhado ao elemento" : "Retângulo limpo"
                return (.rectangle(rect: snap.rect, filled: filled), label, CGPoint(x: snap.rect.midX, y: snap.rect.minY))
            }
            return (.rectangle(rect: rect, filled: filled), "Retângulo limpo", CGPoint(x: rect.midX, y: rect.minY))

        case .ellipse(let rect):
            if let guideMap = visionGuideMap {
                let snap = guideMap.snapRect(rect, threshold: 14.0)
                let isCircle = abs(snap.rect.width - snap.rect.height) <= 1.5
                let label = snap.snappedElement != nil
                    ? (isCircle ? "Círculo alinhado" : "Elipse alinhada")
                    : (isCircle ? "Círculo perfeito" : "Elipse limpa")
                return (.ellipse(rect: snap.rect, filled: filled), label, CGPoint(x: snap.rect.midX, y: snap.rect.minY))
            }
            let isCircle = abs(rect.width - rect.height) <= 1.5
            return (.ellipse(rect: rect, filled: filled), isCircle ? "Círculo perfeito" : "Elipse limpa", CGPoint(x: rect.midX, y: rect.minY))

        case .arrow(let start, let end):
            var snappedEnd = end
            var label = "Seta alinhada"
            if let guideMap = visionGuideMap {
                let snap = guideMap.snapArrowTip(from: start, to: end)
                snappedEnd = snap.point
                if snap.snappedElement != nil { label = "Seta grudada no elemento" }
            }
            return (.arrow(start: start, end: snappedEnd), label, snappedEnd)

        case .line(let start, let end):
            var snappedEnd = end
            if let guideMap = visionGuideMap {
                snappedEnd = guideMap.snapPoint(end, threshold: 14.0).point
            }
            return (.line(start: start, end: snappedEnd), "Linha reta", snappedEnd)
        }
    }

    private func commitSmartAnnotation(
        _ annotation: Annotation,
        rawPoints: [CGPoint],
        filled: Bool,
        bypassSmart: Bool
    ) {
        guard toolbarState.smartGeometryEnabled && !bypassSmart else {
            history.commit { $0.append(annotation) }
            return
        }

        switch annotation.kind {
        case .freehand(_, let isHighlighter):
            if isHighlighter {
                if let guideMap = visionGuideMap {
                    let locked = guideMap.lockHighlighterStroke(rawPoints.isEmpty ? [] : rawPoints, threshold: 16.0)
                    var finalAnn = annotation
                    if !locked.points.isEmpty {
                        finalAnn.kind = .freehand(points: locked.points, isHighlighter: true)
                    }
                    history.commit { $0.append(finalAnn) }
                    if let line = locked.lockedLine {
                        flashSmartFeedback("✓ Grifado na linha de texto", near: CGPoint(x: line.rect.midX, y: line.rect.minY))
                    }
                    return
                }
                history.commit { $0.append(annotation) }
                return
            }

            // Pen: auto-recognize rough shapes on release AND snap magnetically to Vision UI elements!
            // Keep 2-step undo: ⌘Z once reverts back to your raw ink, ⌘Z twice deletes it.
            let sourcePoints = rawPoints.count >= 2 ? rawPoints : {
                if case .freehand(let pts, _) = annotation.kind { return pts }
                return []
            }()

            if let recognized = SnapshotShapeRecognizer.recognize(from: sourcePoints, snapAngles: true) {
                let (snappedKind, label, anchor) = applyVisionSnap(to: recognized, filled: filled)
                var rawSmoothed = annotation
                if sourcePoints.count >= 4 {
                    rawSmoothed.kind = .freehand(points: SnapshotInkSmoother.smoothFreehand(sourcePoints, epsilon: 2.6), isHighlighter: false)
                }
                var snapped = annotation
                snapped.kind = snappedKind
                history.commit { $0.append(rawSmoothed) }
                history.commit { items in
                    if !items.isEmpty { items[items.count - 1] = snapped }
                }
                flashSmartFeedback("✓ \(label) · ⌘Z volta ao traço", near: anchor)
                return
            }

            if sourcePoints.count >= 4 {
                var smoothed = annotation
                let cleanPoints = SnapshotInkSmoother.smoothFreehand(sourcePoints, epsilon: 2.6)
                smoothed.kind = .freehand(points: cleanPoints, isHighlighter: false)
                history.commit { $0.append(smoothed) }
                if let last = cleanPoints.last {
                    flashSmartFeedback("✓ Traço suavizado", near: last)
                }
                return
            }
            history.commit { $0.append(annotation) }

        default:
            history.commit { $0.append(annotation) }
        }
    }

    private func triggerCancel() {
        cancelActiveText()
        delegate?.canvasDidCancel(self)
    }

    // MARK: - Live Annotation Builders

    private func makeInitialAnnotation(tool: AnnotationTool, at point: CGPoint, filled: Bool) -> Annotation? {
        let color = toolbarState.activeColor
        let width = toolbarState.strokeWidth
        switch tool {
        case .pen:
            return Annotation(kind: .freehand(points: [point], isHighlighter: false), color: color, strokeWidth: width)
        case .highlighter:
            return Annotation(kind: .freehand(points: [point], isHighlighter: true), color: color, strokeWidth: width)
        case .arrow:
            return Annotation(kind: .arrow(start: point, end: point), color: color, strokeWidth: width)
        case .line:
            return Annotation(kind: .line(start: point, end: point), color: color, strokeWidth: width)
        case .rectangle:
            return Annotation(kind: .rectangle(rect: CGRect(origin: point, size: .zero), filled: filled), color: color, strokeWidth: width)
        case .ellipse:
            return Annotation(kind: .ellipse(rect: CGRect(origin: point, size: .zero), filled: filled), color: color, strokeWidth: width)
        case .pixelate:
            return Annotation(kind: .pixelate(rect: CGRect(origin: point, size: .zero), blockSize: max(10, width * 2.5)), color: color, strokeWidth: width)
        case .select, .text, .stepBadge:
            return nil
        }
    }

    private func updateLiveAnnotation(
        startPoint: CGPoint,
        currentPoint: CGPoint,
        shiftHeld: Bool,
        controlHeld: Bool,
        filled: Bool
    ) {
        guard var live = liveAnnotation else { return }
        let smartOn = toolbarState.smartGeometryEnabled && !controlHeld
        activeSnapGuides = []
        snappedVisionElement = nil

        switch live.kind {
        case .freehand(_, let isHighlighter):
            if let last = rawFreehandPoints.last, hypot(currentPoint.x - last.x, currentPoint.y - last.y) >= 1.5 {
                rawFreehandPoints.append(currentPoint)
                if isHighlighter && smartOn, let guideMap = visionGuideMap {
                    let locked = guideMap.lockHighlighterStroke(rawFreehandPoints, threshold: 16.0)
                    live.kind = .freehand(points: locked.points, isHighlighter: true)
                    snappedVisionElement = locked.lockedLine
                } else if !isHighlighter && smartOn {
                    let preview = rawFreehandPoints.count >= 6
                        ? SnapshotInkSmoother.smoothFreehand(rawFreehandPoints, epsilon: 2.2)
                        : rawFreehandPoints
                    live.kind = .freehand(points: preview, isHighlighter: false)
                    scheduleHoldToSnap(filled: filled)
                } else {
                    live.kind = .freehand(points: rawFreehandPoints, isHighlighter: isHighlighter)
                }
            }

        case .arrow(let start, _):
            var end = shiftHeld
                ? snapAngle(from: start, to: currentPoint)
                : (smartOn ? SnapshotShapeRecognizer.snapAngle(from: start, to: currentPoint, thresholdDegrees: 7.0) : currentPoint)
            if smartOn, let guideMap = visionGuideMap {
                let snap = guideMap.snapArrowTip(from: start, to: end)
                end = snap.point
                activeSnapGuides = snap.guides
                snappedVisionElement = snap.snappedElement
            }
            live.kind = .arrow(start: start, end: end)

        case .line(let start, _):
            var end = shiftHeld
                ? snapAngle(from: start, to: currentPoint)
                : (smartOn ? SnapshotShapeRecognizer.snapAngle(from: start, to: currentPoint, thresholdDegrees: 7.0) : currentPoint)
            if smartOn, let guideMap = visionGuideMap {
                let snap = guideMap.snapPoint(end, threshold: 14.0)
                end = snap.point
                activeSnapGuides = snap.guides
                snappedVisionElement = snap.snappedElement
            }
            live.kind = .line(start: start, end: end)

        case .rectangle:
            var rect = shiftHeld ? squareRect(from: startPoint, to: currentPoint) : normalizedRect(from: startPoint, to: currentPoint)
            if smartOn, let guideMap = visionGuideMap {
                let snap = guideMap.snapRect(rect, threshold: 14.0)
                rect = snap.rect
                activeSnapGuides = snap.guides
                snappedVisionElement = snap.snappedElement
            }
            live.kind = .rectangle(rect: rect, filled: filled)

        case .ellipse:
            var rect = shiftHeld ? squareRect(from: startPoint, to: currentPoint) : normalizedRect(from: startPoint, to: currentPoint)
            if smartOn, let guideMap = visionGuideMap {
                let snap = guideMap.snapRect(rect, threshold: 14.0)
                rect = snap.rect
                activeSnapGuides = snap.guides
                snappedVisionElement = snap.snappedElement
            }
            live.kind = .ellipse(rect: rect, filled: filled)

        case .pixelate(_, let blockSize):
            let rect = normalizedRect(from: startPoint, to: currentPoint)
            live.kind = .pixelate(rect: rect, blockSize: blockSize)

        case .text, .stepBadge:
            break
        }
        liveAnnotation = live
    }

    private func isMeaningful(_ annotation: Annotation) -> Bool {
        switch annotation.kind {
        case .freehand(let points, _):
            return !points.isEmpty
        case .arrow(let a, let b), .line(let a, let b):
            return hypot(b.x - a.x, b.y - a.y) >= 4
        case .rectangle(let rect, _), .ellipse(let rect, _), .pixelate(let rect, _):
            return rect.width >= 4 && rect.height >= 4
        case .text(_, let text, _):
            return !text.isEmpty
        case .stepBadge:
            return true
        }
    }

    // MARK: - Geometry Helpers

    private func clampToBounds(_ pt: CGPoint) -> CGPoint {
        CGPoint(
            x: max(0, min(bounds.width, pt.x)),
            y: max(0, min(bounds.height, pt.y))
        )
    }

    private func normalizedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
    }

    private func squareRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        let side = max(abs(b.x - a.x), abs(b.y - a.y))
        let x = b.x >= a.x ? a.x : a.x - side
        let y = b.y >= a.y ? a.y : a.y - side
        return CGRect(x: x, y: y, width: side, height: side)
    }

    private func snapAngle(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let length = hypot(dx, dy)
        let angle = atan2(dy, dx)
        let step = CGFloat.pi / 4 // 45 degrees
        let snapped = (angle / step).rounded() * step
        return CGPoint(x: a.x + cos(snapped) * length, y: a.y + sin(snapped) * length)
    }

    private func updateCursor(at pt: CGPoint) {
        if controlHost(at: pt) != nil { NSCursor.arrow.set(); return }
        if let sel = selectionRect?.standardized,
           let handle = SelectionGeometry.hitTestHandle(at: pt, in: sel) {
            ResizeCursors.cursor(for: handle).set()
            return
        }
        guard let sel = selectionRect?.standardized else {
            (captureMode == .area ? NSCursor.crosshair : NSCursor.pointingHand).set()
            return
        }
        if sel.contains(pt) {
            if toolbarState.isRelocateMode {
                NSCursor.openHand.set()
                return
            }
            switch toolbarState.activeTool {
            case .select: NSCursor.openHand.set()
            case .text: NSCursor.iBeam.set()
            default: NSCursor.crosshair.set()
            }
        } else {
            NSCursor.crosshair.set()
        }
    }

    // MARK: - Live AI Studio Execution

    private func refreshStudioProviders() {
        studioDiscovery?.cancel()
        studioDiscovery = Task { [weak self] in
            let options = await SnapshotStudioProviderCatalog.discoverProviders()
            guard !Task.isCancelled else { return }
            self?.applyStudioProviders(options)
        }
    }

    private func applyStudioProviders(_ options: [SnapshotStudioProviderOption]) {
        studioProviderOptions = options
        let choices = options.map { opt -> SnapshotStudioRailState.ProviderChoice in
            var modelIDs = opt.models.map(\.id)
            if !modelIDs.contains(opt.model) && !opt.model.isEmpty {
                modelIDs.insert(opt.model, at: 0)
            }
            return SnapshotStudioRailState.ProviderChoice(
                id: opt.id,
                displayName: opt.displayName,
                shortName: opt.shortName,
                model: opt.model,
                availableModels: Array(modelIDs.prefix(6)),
                isConfigured: opt.isConfigured,
                isLocal: opt.isLocal,
                supportsVision: opt.supportsVision,
                supportsImageGen: opt.supportsImageGen,
                badge: opt.statusBadge
            )
        }
        studioRailState.providers = choices
        let savedBackend = SnapshotStudioProviderCatalog.selectedBackend()
        if !choices.contains(where: { $0.id == studioRailState.selectedProviderID }) {
            if let saved = savedBackend, let match = options.first(where: { $0.backend == saved }) {
                studioRailState.selectedProviderID = match.id
                studioRailState.selectedModel = match.model
            } else if let first = choices.first {
                studioRailState.selectedProviderID = first.id
                studioRailState.selectedModel = first.model
            }
        }
        syncToolbarState()
    }

    private func runStudioPrompt(_ rawPrompt: String) {
        let trimmed = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let sel = selectionRect?.standardized, sel.width >= 8, sel.height >= 8 else { return }

        studioRailState.voice.stopListening(commitFinal: false)
        studioRailState.isProviderPickerOpen = false
        studioRailState.appendMessage(StudioMessage(isUser: true, text: trimmed))
        studioTask?.cancel()
        studioTask = nil
        studioRailState.isThinking = false
        studioState.showOriginalComparison = false
        needsDisplay = true
        if let local = SnapshotStudioAIDirector.parseInstantLocalCommand(trimmed) {
            if case let .export(target) = local.actions.first {
                performStudioExport(target)
            } else {
                applyStudioPlan(local, elements: [], selectionRect: sel, providerTag: "Local")
            }
            return
        }

        guard let option = studioProviderOptions.first(where: { $0.id == studioRailState.selectedProviderID }),
              option.isConfigured else {
            studioRailState.appendMessage(.init(isUser: false, text: "Selecione um provedor configurado para continuar."))
            return
        }
        let allowImageGen = option.allowsImageGeneration(
            selected: SnapshotStudioProviderCatalog.selectedBackend(), input: trimmed
        )
        if SnapshotStudioAIDirector.requestsImageEdit(trimmed), !allowImageGen {
            studioRailState.appendMessage(.init(isUser: false, text: "Para editar imagens, conecte e selecione Gemini ou OpenAI em Ajustes → IA."))
            studioRailState.isProviderPickerOpen = true
            return
        }
        guard let (screenshot, _) = exportSelectionImage() else { return }
        let profile = MiniBoxAIProfile(backend: option.backend, model: studioRailState.activeModelName, endpointURL: option.endpointURL)
        let providerLabel = "\(option.shortName) · \(profile.model)"
        studioRailState.isThinking = true
        studioRailState.thinkingStatus = "Analisando captura com \(providerLabel)…"

        studioTask = Task { @MainActor [weak self, generation = sessionGeneration, revision = selectionRevision] in
            guard let self else { return }
            defer {
                if !Task.isCancelled && self.sessionGeneration == generation {
                    self.studioTask = nil
                    self.studioRailState.isThinking = false
                    self.studioRailState.thinkingStatus = ""
                }
            }
            // Both OCR and vision see the same flattened, redacted selection in canvas coordinates.
            let map = await SnapshotVisionGuideMap.analyze(cgImage: screenshot, logicalBounds: sel, selectionRect: nil)
            guard !Task.isCancelled, self.isCurrent(generation, revision) else { return }
            do {
                let plan = try await SnapshotStudioAIDirector.plan(
                    input: trimmed, screenshot: screenshot, elements: map.elements,
                    selectionRect: sel, profile: profile, allowImageGeneration: allowImageGen
                )
                guard !Task.isCancelled, self.isCurrent(generation, revision) else { return }
                self.studioTask = nil
                self.applyStudioPlan(plan, elements: map.elements, selectionRect: sel, providerTag: providerLabel)
            } catch {
                guard !Task.isCancelled, self.isCurrent(generation, revision) else { return }
                self.studioRailState.appendMessage(.init(isUser: false,
                    text: "Não consegui concluir com \(providerLabel): \(error.localizedDescription)", providerTag: providerLabel))
            }
        }
    }

    func applyStudioPlan(
        _ plan: SnapshotStudioPlan,
        elements: [VisionUIElement],
        selectionRect sel: CGRect,
        providerTag: String
    ) {
        let beforeSnapshot = studioCheckpoint()
        var pills: [String] = []
        var artifacts: [StudioArtifactPreview] = []
        var addedAnnotations: [Annotation] = []
        var nextStep = history.nextStepNumber
        var didMutateCanvas = false
        var deferredExportTarget: String?

        for action in plan.actions {
            switch action {
            case .addAnnotation:
                if let ann = SnapshotStudioAIDirector.annotation(
                    from: action,
                    elements: elements,
                    selectionRect: sel,
                    defaultColor: toolbarState.activeColor,
                    defaultStrokeWidth: toolbarState.strokeWidth,
                    nextStepNumber: nextStep
                ) {
                    if case .stepBadge = ann.kind { nextStep += 1 }
                    addedAnnotations.append(ann)
                    didMutateCanvas = true
                }

            case .setSpotlight(let indices, let normalizedRects, let dimOpacity):
                var rects = normalizedRects
                for idx in indices {
                    if let elRect = SnapshotStudioAIDirector.resolveElementRect(index: idx, elements: elements, selectionRect: sel) {
                        rects.append(SnapshotSpotlightConfig.normalizedRect(elRect, in: sel))
                    }
                }
                if !rects.isEmpty {
                    studioState.spotlight = SnapshotSpotlightConfig(focusRects: rects, dimOpacity: dimOpacity)
                    pills.append("Spotlight")
                    didMutateCanvas = true
                }

            case .clearSpotlight:
                studioState.spotlight = nil
                pills.append("Spotlight removido")
                didMutateCanvas = true

            case .setStudioFrame(let backdropRaw, let title, let caption, let aspectRaw, let windowChrome):
                if !backdropRaw.isEmpty, let parsed = SnapshotStudioBackdrop(rawValue: backdropRaw.lowercased()) {
                    studioState.frame.backdrop = parsed
                }
                if let title { studioState.frame.title = title }
                if let caption { studioState.frame.caption = caption }
                if let aspectRaw, let ratio = Self.parseAspectRatio(aspectRaw) {
                    studioState.frame.aspectRatio = ratio
                }
                if let windowChrome { studioState.frame.showWindowChrome = windowChrome }
                if studioState.frame.backdrop == .none && studioState.frame.aspectRatio == .auto
                    && studioState.frame.displayTitle == nil && studioState.frame.displayCaption == nil
                    && !studioState.frame.showWindowChrome {
                    pills.append("Sem fundo")
                } else {
                    pills.append("Fundo \(studioState.frame.backdrop == .none ? "Card" : studioState.frame.backdrop.title)")
                }
                didMutateCanvas = true

            case .adjustImage(let brightness, let contrast, let saturation, let sharpen, let grayscale, let invert):
                if let brightness { studioState.adjustments.brightness = brightness }
                if let contrast { studioState.adjustments.contrast = contrast }
                if let saturation { studioState.adjustments.saturation = saturation }
                if let sharpen { studioState.adjustments.sharpen = sharpen }
                if let grayscale { studioState.adjustments.grayscale = grayscale }
                if let invert { studioState.adjustments.invert = invert }
                pills.append("Ajuste imagem")
                didMutateCanvas = true

            case .cropTo(let indices, let normalizedRect):
                var cropUnion = CGRect.null
                for idx in indices {
                    if let elRect = SnapshotStudioAIDirector.resolveElementRect(index: idx, elements: elements, selectionRect: sel) {
                        cropUnion = cropUnion.union(elRect)
                    }
                }
                if let n = normalizedRect {
                    let logical = CGRect(
                        x: sel.minX + n.minX * sel.width,
                        y: sel.minY + n.minY * sel.height,
                        width: n.width * sel.width,
                        height: n.height * sel.height
                    )
                    cropUnion = cropUnion.union(logical)
                }
                if !cropUnion.isNull, cropUnion.width >= 16, cropUnion.height >= 16 {
                    let padded = cropUnion.insetBy(dx: -12, dy: -12).intersection(bounds)
                    selectionRect = padded
                    ghostCurrentRawImage = nil
                    scheduleVisionGuideAnalysis()
                    pills.append("Recortado")
                    didMutateCanvas = true
                }

            case .relocate(let elementIndex, let normalizedRect, let dx, let dy, let label):
                let sourceRect: CGRect? = elementIndex.flatMap {
                    SnapshotStudioAIDirector.resolveElementRect(index: $0, elements: elements, selectionRect: sel)
                } ?? normalizedRect.map { n in
                    CGRect(
                        x: sel.minX + n.minX * sel.width,
                        y: sel.minY + n.minY * sel.height,
                        width: n.width * sel.width,
                        height: n.height * sel.height
                    )
                }
                if let src = sourceRect {
                    let dxPt = abs(dx) <= 1.0 && abs(dy) <= 1.0 ? CGFloat(dx) * sel.width : CGFloat(dx)
                    let dyPt = abs(dx) <= 1.0 && abs(dy) <= 1.0 ? CGFloat(dy) * sel.height : CGFloat(dy)
                    let target = src.offsetBy(dx: dxPt, dy: dyPt)
                    relocations.append(VisualRelocationProposal(sourceRect: src, targetRect: target, elementLabel: label))
                    pills.append("Realocação")
                    didMutateCanvas = true
                }

            case .createArtifact(let kind, let title, let content):
                artifacts.append(StudioArtifactPreview(kind: kind, title: title, content: content))
                pills.append(title)

            case .generateImage(let prompt):
                if let data = plan.generatedImageData, let cgImage = Self.decodeCGImage(from: data) {
                    artifacts.append(StudioArtifactPreview(kind: "image", title: "Imagem gerada", content: prompt, image: cgImage))
                    pills.append("Imagem gerada")
                } else {
                    pills.append("Não foi possível abrir a imagem gerada")
                }

            case .clearAnnotations:
                history.clear()
                relocations.removeAll()
                pills.append("Desenhos limpos")
                didMutateCanvas = true

            case .resetStudio:
                studioState = SnapshotStudioState()
                pills.append("Estúdio resetado")
                didMutateCanvas = true

            case .undoLast:
                performUndo()
                didMutateCanvas = true
                pills.append("Desfeito")

            case .export(let target):
                deferredExportTarget = target
            }
        }

        if !addedAnnotations.isEmpty {
            history.commit { $0.append(contentsOf: addedAnnotations) }
            pills.insert("\(addedAnnotations.count) anotaç\(addedAnnotations.count == 1 ? "ão" : "ões")", at: 0)
        }

        // If a Studio Frame was just applied, include a crisp inline preview card right in the chat!
        if studioState.frame.isActive,
           plan.actions.contains(where: { if case .setStudioFrame = $0 { return true }; return false }),
           let rendered = exportSelectionImage()?.0 {
            let label = "Prévia · \(studioState.frame.backdrop == .none ? "Card Estúdio" : studioState.frame.backdrop.title)"
            artifacts.insert(StudioArtifactPreview(kind: "image", title: label, content: label, image: rendered, isFramePreview: true), at: 0)
        }

        let messageID = UUID()
        if didMutateCanvas {
            studioUndo = (messageID, beforeSnapshot)
        } else if deferredExportTarget != nil {
            studioUndo = nil
        }

        let replyText = plan.replyPTBR.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (pills.isEmpty ? "Pronto." : "Aplicado na captura.")
            : plan.replyPTBR

        studioRailState.appendMessage(
            StudioMessage(
                id: messageID,
                isUser: false,
                text: replyText,
                providerTag: providerTag,
                appliedActionPills: pills,
                artifacts: artifacts,
                canUndo: didMutateCanvas,
                proposedExport: deferredExportTarget
            )
        )

        syncToolbarState()
        needsDisplay = true
    }

    private func performStudioExport(_ target: String) {
        switch target {
        case "copy": triggerCopy()
        case "save": triggerSave()
        case "radar": triggerSendToTicker()
        case "chat": triggerAskPrism()
        default: break
        }
    }

    private func studioCheckpoint() -> StudioTurnSnapshot {
        StudioTurnSnapshot(history: history.snapshot(), relocations: relocations,
                           studioState: studioState, selectionRect: selectionRect)
    }

    private func recordStudioEdit(_ text: String, before: StudioTurnSnapshot) {
        let message = StudioMessage(isUser: false, text: text, canUndo: true)
        studioUndo = (message.id, before)
        studioRailState.appendMessage(message)
    }

    private func undoStudioTurn(messageID: UUID) {
        guard let (id, snap) = studioUndo, id == messageID,
              studioRailState.messages.contains(where: { $0.id == id && $0.canUndo }) else { return }
        history.restore(snap.history)
        relocations = snap.relocations
        studioState = snap.studioState
        if selectionRect != snap.selectionRect {
            selectionRect = snap.selectionRect
            scheduleVisionGuideAnalysis()
        }
        syncToolbarState()
        needsDisplay = true
        ToastHUD.shared.show(title: "Edição desfeita", symbolName: "arrow.uturn.backward", accent: MiniBoxTheme.signalAmber, duration: 1.8)
    }

    private static func parseAspectRatio(_ raw: String) -> SnapshotAspectRatio? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "auto": return .auto
        case "16:9", "widescreen", "widescreen16x9": return .widescreen16x9
        case "4:3", "classic4x3": return .classic4x3
        case "1:1", "square", "square1x1", "quadrado": return .square1x1
        case "9:16", "vertical", "vertical9x16", "stories": return .vertical9x16
        default: return nil
        }
    }

    private static func decodeCGImage(from data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}

/// Ensures toolbar buttons and the inline IA Studio Rail respond on the very first click inside a non-activating `.screenSaver` overlay.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

private final class TooltipHost: NSHostingView<CaptureTooltipPill> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
