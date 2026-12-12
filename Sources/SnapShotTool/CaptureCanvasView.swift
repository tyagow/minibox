import AppKit
import CoreGraphics
import MiniBoxCore
import SwiftUI

@MainActor
public protocol CaptureCanvasDelegate: AnyObject {
    func canvasDidActivateSelection(_ canvas: CaptureCanvasView)
    func canvas(_ canvas: CaptureCanvasView, didRequestCopy image: CGImage, pixelSize: CGSize)
    func canvas(_ canvas: CaptureCanvasView, didRequestSave image: CGImage)
    func canvas(_ canvas: CaptureCanvasView, didRequestPin image: CGImage, screenRect: NSRect)
    func canvas(_ canvas: CaptureCanvasView, didRequestAskPrism image: CGImage, pixelSize: CGSize)
    func canvas(_ canvas: CaptureCanvasView, didSendToTicker image: CGImage)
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
    }

    public weak var delegate: CaptureCanvasDelegate?
    public let capturedDisplay: CapturedDisplay

    public var selectionRect: CGRect? {
        didSet {
            toolbarState.hasSelection = selectionRect != nil
            layoutToolbar()
            needsDisplay = true
        }
    }

    var onPrumo: (@MainActor (PrumoRule, PrumoAnchor) -> Void)? {
        didSet { toolbarState.prumoAvailable = onPrumo != nil }
    }
    var onIncludeMiniBox: (@MainActor () -> Void)?

    private let toolbarState = CaptureToolbarState()
    private var toolbarHostView: NSHostingView<FloatingToolbarView>?
    private var wideToolbarSize = CGSize.zero
    private var compactToolbarSize = CGSize.zero
    private var history = AnnotationHistory()
    private var liveAnnotation: Annotation?
    private var selectedAnnotationID: UUID?
    private var dragMode: DragMode = .none
    private var currentMousePoint: CGPoint = .zero
    private var hoveredHandle: SelectionHandle?
    private var trackingArea: NSTrackingArea?

    // Inline text editing
    private var activeTextField: NSTextField?
    private var activeTextOrigin: CGPoint?

    // Handle appearance
    private let handleSize: CGFloat = 10
    private let hoveredHandleSize: CGFloat = 14

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public init(frame: NSRect, capturedDisplay: CapturedDisplay, preselectFullScreen: Bool = false) {
        self.capturedDisplay = capturedDisplay
        super.init(frame: frame)
        setupToolbar()
        if preselectFullScreen {
            selectFullScreen()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func clearSelectionFromOtherDisplay() {
        commitActiveTextIfNeeded()
        selectionRect = nil
        selectedAnnotationID = nil
        liveAnnotation = nil
        history = AnnotationHistory()
        syncToolbarState()
    }

    public func selectFullScreen() {
        commitActiveTextIfNeeded()
        selectionRect = bounds
        delegate?.canvasDidActivateSelection(self)
        syncToolbarState()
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
        toolbarState.onUndo = { [weak self] in self?.performUndo() }
        toolbarState.onRedo = { [weak self] in self?.performRedo() }
        toolbarState.onClear = { [weak self] in self?.clearAnnotations() }
        toolbarState.onCopy = { [weak self] in self?.triggerCopy() }
        toolbarState.onSave = { [weak self] in self?.triggerSave() }
        toolbarState.onPin = { [weak self] in self?.triggerPin() }
        toolbarState.onAskPrism = { [weak self] in self?.triggerAskPrism() }
        toolbarState.onPrumo = { [weak self] in
            guard let self, let selection = self.selectionRect, let sealed = self.onPrumo else { return }
            let display = self.capturedDisplay
            let scale = display.scaleFactor
            let pixels = selection.applying(.init(scaleX: scale, y: scale)).integral
            guard let crop = display.image.cropping(to: pixels) else { return }
            let selected = pixels.applying(.init(scaleX: 1 / scale, y: 1 / scale))
            let front = display.windows.first { $0.frame.intersects(selected) }
            let anchor = front.flatMap { window -> PrumoAnchor? in
                guard window.frame.contains(selected) else { return nil }
                return PrumoAnchor(window: window.target, windowSize: window.frame.size,
                                   rect: selected.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY))
            }
            self.toolbarState.prumoDraft = PrumoDraft(crop: crop, scale: scale, anchor: anchor,
                source: display.image, pixels: pixels, includeMiniBox: display.includesMiniBox ? nil : self.onIncludeMiniBox, onSeal: sealed)
        }
        toolbarState.onSendToTicker = { [weak self] in
            guard let self, let (image, _) = self.exportSelectionImage() else { return }
            self.toolbarState.tickerDraft = SnapShotTickerDraft(image: image) { [weak self] in
                guard let self else { return }
                self.delegate?.canvas(self, didSendToTicker: image)
            }
        }
        toolbarState.onCancel = { [weak self] in self?.triggerCancel() }

        let host = NSHostingView(rootView: FloatingToolbarView(state: toolbarState, compact: true))
        addSubview(host)
        // Measure both arrangements once, outside the mouse-drag path.
        compactToolbarSize = host.fittingSize
        host.rootView = FloatingToolbarView(state: toolbarState, compact: false)
        wideToolbarSize = host.fittingSize
        host.isHidden = true
        self.toolbarHostView = host
    }

    private func syncToolbarState() {
        toolbarState.canUndo = history.canUndo
        toolbarState.canRedo = history.canRedo
        toolbarState.annotationCount = history.items.count
        toolbarState.hasSelection = selectionRect != nil
        layoutToolbar()
    }

    private func layoutToolbar() {
        guard let host = toolbarHostView else { return }
        guard let sel = selectionRect, sel.width >= 8, sel.height >= 8 else {
            host.isHidden = true
            return
        }
        if case .creatingSelection = dragMode {
            host.isHidden = true
            return
        }

        host.isHidden = false
        let wide = Self.toolbarFrame(size: wideToolbarSize, selection: sel, bounds: bounds)
        let compact = Self.toolbarFrame(size: compactToolbarSize, selection: sel, bounds: bounds)
        let useCompact = !bounds.contains(wide) || (wide.intersects(sel) && !compact.intersects(sel))
        if host.rootView.compact != useCompact {
            host.rootView = FloatingToolbarView(state: toolbarState, compact: useCompact)
        }
        host.frame = useCompact ? compact : wide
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
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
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

        // 2. Dim outside selection (or dim whole screen before selection begins)
        ctx.saveGState()
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.46))
        if let sel = selectionRect?.standardized, sel.width > 0, sel.height > 0 {
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(sel)
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
        } else {
            ctx.fill(bounds)
        }
        ctx.restoreGState()

        // 3. Draw committed + live annotations clipped inside the selection
        if let sel = selectionRect?.standardized, sel.width >= 2, sel.height >= 2 {
            ctx.saveGState()
            ctx.clip(to: sel)
            for item in history.items {
                AnnotationRenderer.draw(
                    item,
                    in: ctx,
                    sourceImage: capturedDisplay.image,
                    logicalBounds: bounds,
                    isSelected: item.id == selectedAnnotationID
                )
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
            ctx.restoreGState()

            drawSelectionChrome(sel, in: ctx)
        } else {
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

        // Compact instruction pill near top-center
        let text = "Drag to select region  •  ⌘A Full Screen  •  Esc Cancel"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let size = attrStr.size()
        let pill = CGRect(
            x: (bounds.width - size.width - 28) / 2,
            y: 36,
            width: size.width + 28,
            height: size.height + 14
        )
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

        attrStr.draw(at: CGPoint(x: pill.minX + 14, y: pill.minY + 7))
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

        // Pixel dimension badge (Retina pixels)
        let scale = capturedDisplay.scaleFactor
        let pxW = Int((sel.width * scale).rounded())
        let pxH = Int((sel.height * scale).rounded())
        let label = "\(pxW) × \(pxH)"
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
    }

    // MARK: - Mouse Events

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        // Always let resize handles win clicks so the floating toolbar never blocks corners
        if let sel = selectionRect?.standardized,
           SelectionGeometry.hitTestHandle(at: local, in: sel) != nil {
            return self
        }
        return super.hitTest(point)
    }

    public override func mouseMoved(with event: NSEvent) {
        currentMousePoint = convert(event.locationInWindow, from: nil)
        let newHovered: SelectionHandle?
        if let sel = selectionRect?.standardized {
            newHovered = SelectionGeometry.hitTestHandle(at: currentMousePoint, in: sel)
        } else {
            newHovered = nil
        }
        if newHovered != hoveredHandle {
            hoveredHandle = newHovered
            needsDisplay = true
        }
        updateCursor(at: currentMousePoint)
        if selectionRect == nil {
            needsDisplay = true
        }
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        currentMousePoint = pt

        // If typing inline text, commit it before handling the next click
        if activeTextField != nil {
            commitActiveTextIfNeeded()
            return
        }

        // Always allow resizing via corner/edge handles first, regardless of active tool or toolbar proximity
        if let sel = selectionRect?.standardized,
           let handle = SelectionGeometry.hitTestHandle(at: pt, in: sel) {
            hoveredHandle = handle
            dragMode = .resizingSelection(handle: handle, initialRect: sel)
            ResizeCursors.cursor(for: handle).set()
            needsDisplay = true
            return
        }

        // If user clicked inside toolbar subview, let SwiftUI handle it
        if let toolbar = toolbarHostView, !toolbar.isHidden, toolbar.frame.contains(pt) {
            super.mouseDown(with: event)
            return
        }

        // No selection yet -> start dragging a new selection rectangle
        guard let sel = selectionRect?.standardized else {
            delegate?.canvasDidActivateSelection(self)
            dragMode = .creatingSelection(anchor: pt)
            selectionRect = CGRect(origin: pt, size: .zero)
            return
        }

        // Click outside selection -> start a fresh selection (only if no annotations yet, or holding Option)
        if !sel.contains(pt) {
            if history.items.isEmpty || event.modifierFlags.contains(.option) {
                selectedAnnotationID = nil
                dragMode = .creatingSelection(anchor: pt)
                selectionRect = CGRect(origin: pt, size: .zero)
            }
            return
        }

        // Inside selection! Handle according to active tool
        switch toolbarState.activeTool {
        case .select:
            if let hit = history.items.last(where: { $0.hitTest(point: pt) }) {
                selectedAnnotationID = hit.id
                dragMode = .movingAnnotation(id: hit.id, lastPoint: pt, snapshotBeforeMove: history.items)
                needsDisplay = true
            } else {
                selectedAnnotationID = nil
                dragMode = .movingSelection(startPoint: pt, initialRect: sel)
                needsDisplay = true
            }

        case .stepBadge:
            let radius = max(13, toolbarState.strokeWidth * 2.8)
            let num = history.nextStepNumber
            let badge = Annotation(
                kind: .stepBadge(center: pt, number: num, radius: radius),
                color: toolbarState.activeColor,
                strokeWidth: toolbarState.strokeWidth
            )
            history.commit { $0.append(badge) }
            syncToolbarState()
            needsDisplay = true

        case .text:
            beginInlineText(at: pt)

        case .pen, .highlighter, .arrow, .line, .rectangle, .ellipse, .pixelate:
            selectedAnnotationID = nil
            let filled = toolbarState.filledShapes || event.modifierFlags.contains(.option)
            dragMode = .drawingAnnotation(startPoint: pt, filled: filled)
            liveAnnotation = makeInitialAnnotation(tool: toolbarState.activeTool, at: pt, filled: filled)
            needsDisplay = true
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        currentMousePoint = pt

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
            updateLiveAnnotation(startPoint: startPoint, currentPoint: pt, shiftHeld: shiftHeld, filled: filled)
            needsDisplay = true
        }
    }

    public override func mouseUp(with event: NSEvent) {
        defer {
            dragMode = .none
            layoutToolbar()
            needsDisplay = true
        }

        switch dragMode {
        case .creatingSelection:
            if let sel = selectionRect, sel.width < 8 || sel.height < 8 {
                selectionRect = nil
            }
            syncToolbarState()

        case .movingAnnotation(_, _, let snapshot):
            if history.items != snapshot {
                history.pushSnapshot(snapshot)
                syncToolbarState()
            }

        case .drawingAnnotation:
            if let finished = liveAnnotation, isMeaningful(finished) {
                history.commit { $0.append(finished) }
                syncToolbarState()
            }
            liveAnnotation = nil

        case .none, .movingSelection, .resizingSelection:
            break
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        guard selectionRect != nil else { return }
        let delta: CGFloat = event.scrollingDeltaY > 0 ? 1.0 : -1.0
        adjustStrokeWidth(by: delta)
    }

    // MARK: - Keyboard Shortcuts

    public override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers ?? ""

        // Escape cancels overlay (or deselects)
        if event.keyCode == 53 { // Esc
            if activeTextField != nil {
                cancelActiveText()
            } else {
                triggerCancel()
            }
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

        // Single-key tool shortcuts (when no modifiers)
        if flags.isEmpty || flags == .shift {
            if chars == "[" {
                adjustStrokeWidth(by: -1.5)
                return
            }
            if chars == "]" {
                adjustStrokeWidth(by: 1.5)
                return
            }
            if let tool = AnnotationTool.from(character: chars) {
                toolbarState.activeTool = tool
                if tool != .select {
                    selectedAnnotationID = nil
                }
                needsDisplay = true
                return
            }
        }
    }

    // MARK: - Inline Text Editor

    private func beginInlineText(at point: CGPoint) {
        commitActiveTextIfNeeded()

        let fontSize = max(16, toolbarState.strokeWidth * 4.2)
        let field = NSTextField(frame: NSRect(x: point.x - 4, y: point.y - 4, width: 260, height: fontSize + 14))
        field.isBezeled = false
        field.drawsBackground = true
        field.backgroundColor = NSColor.black.withAlphaComponent(0.55)
        field.textColor = toolbarState.activeColor.nsColor
        field.font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        field.placeholderString = "Type note, press Enter..."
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
        selectedAnnotationID = nil
        syncToolbarState()
        needsDisplay = true
        window?.makeFirstResponder(self)
    }

    private func adjustStrokeWidth(by delta: CGFloat) {
        let clamped = max(1.5, min(18.0, toolbarState.strokeWidth + delta))
        toolbarState.strokeWidth = clamped
    }

    private func exportSelectionImage() -> (CGImage, CGRect)? {
        commitActiveTextIfNeeded()
        guard let sel = selectionRect?.standardized, sel.width >= 2, sel.height >= 2 else {
            return nil
        }
        guard let rendered = AnnotationRenderer.renderComposite(
            sourceImage: capturedDisplay.image,
            logicalBounds: bounds,
            selectionRect: sel,
            annotations: history.items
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

    private func triggerAskPrism() {
        guard let (image, _) = exportSelectionImage() else { return }
        delegate?.canvas(
            self,
            didRequestAskPrism: image,
            pixelSize: CGSize(width: image.width, height: image.height)
        )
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
        filled: Bool
    ) {
        guard var live = liveAnnotation else { return }
        switch live.kind {
        case .freehand(var points, let isHighlighter):
            if let last = points.last, hypot(currentPoint.x - last.x, currentPoint.y - last.y) >= 1.5 {
                points.append(currentPoint)
                live.kind = .freehand(points: points, isHighlighter: isHighlighter)
            }

        case .arrow(let start, _):
            let end = shiftHeld ? snapAngle(from: start, to: currentPoint) : currentPoint
            live.kind = .arrow(start: start, end: end)

        case .line(let start, _):
            let end = shiftHeld ? snapAngle(from: start, to: currentPoint) : currentPoint
            live.kind = .line(start: start, end: end)

        case .rectangle:
            let rect = shiftHeld ? squareRect(from: startPoint, to: currentPoint) : normalizedRect(from: startPoint, to: currentPoint)
            live.kind = .rectangle(rect: rect, filled: filled)

        case .ellipse:
            let rect = shiftHeld ? squareRect(from: startPoint, to: currentPoint) : normalizedRect(from: startPoint, to: currentPoint)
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
        if let sel = selectionRect?.standardized,
           let handle = SelectionGeometry.hitTestHandle(at: pt, in: sel) {
            ResizeCursors.cursor(for: handle).set()
            return
        }
        if let toolbar = toolbarHostView, !toolbar.isHidden, toolbar.frame.contains(pt) {
            NSCursor.arrow.set()
            return
        }
        guard let sel = selectionRect?.standardized else {
            NSCursor.crosshair.set()
            return
        }
        if sel.contains(pt) {
            switch toolbarState.activeTool {
            case .select: NSCursor.openHand.set()
            case .text: NSCursor.iBeam.set()
            default: NSCursor.crosshair.set()
            }
        } else {
            NSCursor.crosshair.set()
        }
    }
}
