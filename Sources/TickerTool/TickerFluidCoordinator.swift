import AppKit
import MiniBoxCore
import SwiftUI

/// Bridges `TickerHUDController` to `FluidSceneCoordinator` for Modo Livre (`Faixa` + `Leitura` + `Lente`).
@MainActor
final class TickerFluidCoordinator {
    private static let stripOriginKey = "minibox.ticker.fluidStripOrigin"
    private static let stripWidthKey = "minibox.ticker.fluidStripWidth"

    private weak var controller: TickerHUDController?
    private let defaults: UserDefaults
    let scene: FluidSceneCoordinator

    private var savedStripOrigin: CGPoint?
    private var savedStripWidth: CGFloat?
    private var readingItemID: UUID?
    private var activeLensKind: FluidLensKind?
    private var lensDockedInlineIDs: Set<UUID> = []
    private var drawerOpen = false
    private var originalExpanded = false
    private var manualItemSizes: [UUID: CGSize] = [:]
    private var readingFrameBeforeMaximize: CGRect?

    var isReadingMaximized: Bool {
        readingFrameBeforeMaximize != nil
    }

    /// Screen rect of the currently open Fluid card or strip so Teatro opens on the exact same monitor.
    var activeAnchorFrame: CGRect? {
        scene.frame(for: .reading) ?? scene.frame(for: .strip)
    }

    init(controller: TickerHUDController, defaults: UserDefaults, scene: FluidSceneCoordinator) {
        self.controller = controller
        self.defaults = defaults
        self.scene = scene
        if let raw = defaults.string(forKey: Self.stripOriginKey) {
            savedStripOrigin = NSPointFromString(raw)
        }
        let w = defaults.double(forKey: Self.stripWidthKey)
        if w >= 340 { savedStripWidth = CGFloat(w) }
    }

    var isVisible: Bool {
        scene.isVisible(.strip) || scene.isVisible(.reading)
    }

    var stripFrame: CGRect? {
        scene.frame(for: .strip)
    }

    var readingFrame: CGRect? {
        scene.frame(for: .reading)
    }

    var lensFrame: CGRect? {
        scene.frame(for: .lens)
    }

    func showStrip(userInitiated: Bool) {
        guard let controller, controller.place == .floating, NSApp != nil else { return }
        let pointerVisible = activeVisibleFrame()
        let existingOrSavedAnchor: CGRect? = scene.frame(for: .strip)
            ?? savedStripOrigin.map { CGRect(origin: $0, size: CGSize(width: savedStripWidth ?? 532, height: 50)) }
        let anchorOnPointerScreen = existingOrSavedAnchor.map {
            pointerVisible.contains(CGPoint(x: $0.midX, y: $0.midY))
        } ?? false
        let visible = (userInitiated && !anchorOnPointerScreen)
            ? pointerVisible
            : visibleFrame(anchoredTo: existingOrSavedAnchor)
        var size = FluidSpatialLayout.preferredSize(for: .strip, scale: controller.config.displayScale.metrics)
        if let savedStripWidth {
            size.width = min(FluidSpatialLayout.maxSize(for: .strip, in: visible).width, max(340, savedStripWidth))
        }
        let origin: CGPoint
        if userInitiated && !anchorOnPointerScreen {
            origin = CGPoint(x: (visible.midX - size.width / 2).rounded(), y: (visible.maxY - size.height - 14).rounded())
            saveStripOrigin(origin)
        } else if let saved = savedStripOrigin,
                  NSScreen.screens.contains(where: { $0.frame.contains(CGPoint(x: saved.x + size.width * 0.5, y: saved.y + size.height * 0.5)) }) {
            origin = saved
        } else {
            origin = CGPoint(x: (visible.midX - size.width / 2).rounded(), y: (visible.maxY - size.height - 14).rounded())
        }
        let target = FluidSpatialLayout.clamp(CGRect(origin: origin, size: size), to: visible)

        scene.upsert(
            role: .strip,
            targetFrame: target,
            focusPolicy: .passive,
            accessibilityTitle: "Radar — Faixa",
            isProtected: false,
            isManuallyPositioned: savedStripOrigin != nil,
            isManuallyResized: savedStripWidth != nil,
            profile: userInitiated ? .reposition : .bloom,
            onManualMove: { [weak self] moved in
                self?.saveStripOrigin(moved.origin)
            },
            onManualResize: { [weak self] resized in
                self?.saveStripWidth(resized.width)
                self?.saveStripOrigin(resized.origin)
            },
            content: TickerFluidStripView(
                controller: controller,
                onResizeBegin: { [weak self] in self?.scene.beginResize(role: .strip) },
                onResize: { [weak self] frame in self?.scene.continueResize(role: .strip, frame: frame) },
                onResizeEnd: { [weak self] frame in self?.scene.endResize(role: .strip, frame: frame) }
            )
        )
    }

    /// Computes the calm, content-aware size profile for a Radar item (short brief vs decision vs wide compare/table).
    func contentProfile(for item: TickerItem, drawerOpen: Bool, originalExpanded: Bool, detachedLens: FluidLensKind?) -> FluidContentProfile {
        let reading = controller?.reader.reading(for: item)
        let presentation = reading?.presentation
        let hasInputs = item.interaction?.blocks.contains(where: \.isInput) == true
        let hasInlineVisual = item.visual != nil && detachedLens == nil
        let bodyText = [item.details, item.fullContent].compactMap { $0 }.joined(separator: "\n")
        let hasTable = bodyText.contains("\n|") || presentation?.kind == .compare

        let shape: FluidContentProfile.Shape
        let bodyH: CGFloat
        let preferredViewport: CGSize?
        if let decisionSheet = item.interaction?.decisionSheet, !decisionSheet.items.isEmpty {
            shape = .wideData
            preferredViewport = nil
            bodyH = min(560, max(380, CGFloat(decisionSheet.items.count) * 155))
        } else if let visualMock = item.visual?.visualMock, detachedLens != .visualMock {
            shape = .visualMock
            preferredViewport = CGSize(width: visualMock.viewport.width, height: visualMock.viewport.height)
            bodyH = min(560, max(360, CGFloat(visualMock.viewport.height) * 0.72 + 120))
        } else if detachedLens == .visualMock || detachedLens == .localPrototype {
            shape = .standardDecision
            preferredViewport = nil
            bodyH = 230 + (hasInputs ? 110 : 0)
        } else if hasTable || originalExpanded || (item.interaction?.blocks.contains(where: { if case .codeDiff = $0 { return true }; return false }) == true && detachedLens != .codeDiff) {
            shape = .wideData
            preferredViewport = nil
            bodyH = hasInlineVisual ? 340 : 260
        } else if presentation?.kind == .metric || presentation?.kind == .timeline || hasInputs || hasInlineVisual || (presentation?.facts.count ?? 0) >= 2 {
            shape = .standardDecision
            preferredViewport = nil
            bodyH = (hasInlineVisual ? 290 : 215) + (hasInputs ? 90 : 0)
        } else {
            shape = .compactBrief
            preferredViewport = nil
            let bulletCount = presentation?.points.count ?? 0
            bodyH = 125 + CGFloat(min(3, bulletCount)) * 28
        }

        return FluidContentProfile(
            shape: shape,
            estimatedBodyHeight: bodyH,
            hasActionBar: item.isAnswerablePendingInteraction,
            isChatDrawerOpen: drawerOpen,
            isRawExpanded: originalExpanded,
            preferredViewport: preferredViewport
        )
    }

    func openReading(for item: TickerItem) {
        guard let controller, controller.place == .floating, NSApp != nil else { return }
        if !scene.isVisible(.strip) {
            showStrip(userInitiated: true)
        }
        let isNewItem = (readingItemID != item.id)
        readingItemID = item.id
        // A remembered lens ("original, sempre assim") is honored the moment the card opens.
        let perspective = controller.handsFree.effectivePerspective(for: item)
        if isNewItem {
            controller.handsFree.cancelWhisper()
            drawerOpen = false
            originalExpanded = Self.opensOriginalExpanded(perspective, item: item)
            readingFrameBeforeMaximize = nil
        }

        // Always solve Leitura & Lente on the SAME monitor as Faixa — never teleport across displays when cursor moves.
        let stripAnchor = scene.frame(for: .strip)
        let visible = visibleFrame(anchoredTo: stripAnchor)
        let anchor = stripAnchor ?? CGRect(x: visible.midX - 240, y: visible.maxY - 64, width: 480, height: 50)
        let scale = controller.config.displayScale.metrics

        let extracted = TickerFluidLensPayload.extract(from: item)
        let wantsLens = extracted != nil && !lensDockedInlineIDs.contains(item.id) && readingFrameBeforeMaximize == nil
            && Self.allowsDetachedLens(perspective)

        let profile = contentProfile(for: item, drawerOpen: drawerOpen, originalExpanded: originalExpanded, detachedLens: wantsLens ? extracted?.kind : nil)
        let autoReadingSize = FluidSpatialLayout.preferredReadingSize(profile: profile, scale: scale, in: visible)
        let readingSize = manualItemSizes[item.id] ?? autoReadingSize

        let readingRect: CGRect
        let lensRect: CGRect?
        if let maximized = readingFrameBeforeMaximize != nil ? FluidSpatialLayout.maximizedFrame(in: visible) : nil {
            readingRect = maximized
            lensRect = nil
        } else if wantsLens, let payload = extracted {
            let lensSize = FluidSpatialLayout.preferredSize(for: .lens, lensKind: payload.kind, scale: scale)
            let occupied = scene.occupiedFrames(excluding: [.strip, .reading, .lens])
            let pair = FluidSpatialLayout.solveReadingAndLensPair(
                anchor: anchor,
                readingSize: readingSize,
                lensSize: lensSize,
                lensKind: payload.kind,
                occupied: occupied,
                in: visible
            )
            readingRect = pair.reading
            lensRect = pair.lens
        } else {
            readingRect = FluidSpatialLayout.solveReadingFrame(anchor: anchor, preferredSize: readingSize, in: visible)
            lensRect = nil
        }

        let detachedKind = (lensRect != nil) ? extracted?.kind : nil
        activeLensKind = detachedKind

        let readingView = TickerFluidReadingView(
            controller: controller,
            itemID: item.id,
            detachedLensKind: detachedKind,
            canDetachLens: extracted != nil,
            isMaximized: readingFrameBeforeMaximize != nil,
            onToggleLens: { [weak self] in
                self?.toggleLens(for: item)
            },
            onToggleMaximize: { [weak self] in
                self?.toggleMaximizeReading()
            },
            onClose: { [weak controller] in
                controller?.closeDetail()
            },
            onDrawerExpandedChange: { [weak self] expanded in
                self?.handleDynamicExpansion(item: item, drawer: expanded, original: nil)
            },
            onOriginalExpandedChange: { [weak self] expanded in
                self?.handleDynamicExpansion(item: item, drawer: nil, original: expanded)
            },
            onResizeBegin: { [weak self] in self?.scene.beginResize(role: .reading) },
            onResize: { [weak self] frame in self?.scene.continueResize(role: .reading, frame: frame) },
            onResizeEnd: { [weak self] frame in
                self?.readingFrameBeforeMaximize = nil
                self?.manualItemSizes[item.id] = frame.size
                self?.scene.endResize(role: .reading, frame: frame)
            },
            onResetAutoSize: { [weak self] in
                self?.resetReadingAutoSize(for: item)
            }
        )

        scene.upsert(
            role: .reading,
            targetFrame: readingRect,
            bloomFrom: anchor,
            focusPolicy: .keyOnClick,
            accessibilityTitle: "Radar — Leitura",
            isProtected: controller.isProtected,
            isManuallyResized: manualItemSizes[item.id] != nil,
            profile: .bloom,
            onEscape: { [weak controller] in
                controller?.closeDetail()
            },
            onKeyDown: { [weak self] event in
                self?.handleReadingKeyDown(event) ?? false
            },
            onPerformKeyEquivalent: { [weak self] event in
                self?.handleReadingKeyEquivalent(event) ?? false
            },
            content: readingView
        )

        if let payload = extracted, let lensRect {
            let isInteractivePrototype = payload.kind == .visualMock || payload.kind == .localPrototype
            let lensView = TickerFluidLensView(
                payload: payload,
                sourceLabel: item.source,
                displayScale: controller.config.displayScale,
                accent: controller.config.accentSwatch.color,
                onDockInline: { [weak self] in
                    self?.dockLensInline(for: item)
                },
                controller: controller,
                itemID: item.id,
                onOpenTheater: { [weak controller] in
                    guard let controller else { return }
                    TickerTheaterWindowController.shared.open(item: item, controller: controller)
                },
                onResizeBegin: { [weak self] in self?.scene.beginResize(role: .lens) },
                onResize: { [weak self] frame in self?.scene.continueResize(role: .lens, frame: frame) },
                onResizeEnd: { [weak self] frame in self?.scene.endResize(role: .lens, frame: frame) }
            )
            scene.upsert(
                role: .lens,
                targetFrame: lensRect,
                bloomFrom: readingRect,
                focusPolicy: isInteractivePrototype ? .keyOnClick : .keyOnDemand,
                accessibilityTitle: "Radar — \(payload.kind.title)",
                isProtected: isInteractivePrototype,
                profile: .bloom,
                onEscape: { [weak self] in
                    self?.dockLensInline(for: item)
                },
                content: lensView
            )
        } else {
            scene.dismiss(role: .lens, retractTo: readingRect)
        }
    }

    private func handleDynamicExpansion(item: TickerItem, drawer: Bool?, original: Bool?) {
        guard let controller, readingItemID == item.id, readingFrameBeforeMaximize == nil else { return }
        if let drawer { drawerOpen = drawer }
        if let original { originalExpanded = original }
        let visible = visibleFrame(anchoredTo: scene.frame(for: .reading) ?? scene.frame(for: .strip))
        let profile = contentProfile(for: item, drawerOpen: drawerOpen, originalExpanded: originalExpanded, detachedLens: activeLensKind)
        var targetSize = FluidSpatialLayout.preferredReadingSize(profile: profile, scale: controller.config.displayScale.metrics, in: visible)
        if let manual = manualItemSizes[item.id] {
            // Preserve user's chosen width, only grow height smoothly if drawer/original needs room.
            targetSize.width = manual.width
            targetSize.height = max(manual.height, targetSize.height)
        }
        scene.updateContentSize(role: .reading, size: targetSize, respectManualResize: false)
    }

    func toggleMaximizeReading() {
        guard let controller,
              let id = readingItemID,
              let item = (controller.frozenItems ?? controller.visibleItems).first(where: { $0.id == id })
                  ?? controller.store.items.first(where: { $0.id == id }) else { return }
        if readingFrameBeforeMaximize != nil {
            readingFrameBeforeMaximize = nil
        } else {
            readingFrameBeforeMaximize = scene.frame(for: .reading)
                ?? CGRect(x: 0, y: 0, width: 520, height: 560)
        }
        openReading(for: item)
    }

    private func resetReadingAutoSize(for item: TickerItem) {
        readingFrameBeforeMaximize = nil
        manualItemSizes.removeValue(forKey: item.id)
        scene.clearManualResize(.reading)
        handleDynamicExpansion(item: item, drawer: nil, original: nil)
    }

    func closeReading(immediate: Bool = false) {
        controller?.handsFree.cancelWhisper()
        let anchor = scene.frame(for: .strip)
        let readingAnchor = scene.frame(for: .reading) ?? anchor
        readingItemID = nil
        activeLensKind = nil
        readingFrameBeforeMaximize = nil
        scene.dismiss(role: .lens, retractTo: readingAnchor, immediate: immediate)
        scene.dismiss(role: .reading, retractTo: anchor, immediate: immediate)
    }

    func hideAll(immediate: Bool = true) {
        controller?.handsFree.cancelWhisper()
        readingItemID = nil
        activeLensKind = nil
        readingFrameBeforeMaximize = nil
        scene.dismiss(role: .lens, immediate: immediate)
        scene.dismiss(role: .reading, immediate: immediate)
        scene.dismiss(role: .strip, immediate: immediate)
    }

    func resetPosition() {
        defaults.removeObject(forKey: Self.stripOriginKey)
        savedStripOrigin = nil
        if scene.isVisible(.strip) {
            showStrip(userInitiated: true)
            if let id = readingItemID, let item = controller?.store.items.first(where: { $0.id == id }) {
                openReading(for: item)
            }
        }
    }

    // MARK: - Preferred Perspective

    /// The text lenses keep the reading inline; the visual lenses fall back to automatic extraction.
    static func allowsDetachedLens(_ perspective: VisualLensPerspective?) -> Bool {
        perspective != .original && perspective != .sentences
    }

    /// "Original" opens with the sender's text unfolded, when the card has a body to unfold.
    static func opensOriginalExpanded(_ perspective: VisualLensPerspective?, item: TickerItem) -> Bool {
        guard perspective == .original else { return false }
        let body = [item.details, item.fullContent].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        return body.contains { !$0.isEmpty && $0 != item.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Re-lays out the open card after a voice lens: "original" unfolds the text, a text lens docks the Lente.
    func applyPerspective(for item: TickerItem) {
        guard let controller, readingItemID == item.id else { return }
        originalExpanded = Self.opensOriginalExpanded(controller.handsFree.effectivePerspective(for: item), item: item)
        openReading(for: item)
    }

    // MARK: - Lens Docking

    private func toggleLens(for item: TickerItem) {
        if activeLensKind != nil {
            dockLensInline(for: item)
        } else {
            lensDockedInlineIDs.remove(item.id)
            openReading(for: item)
        }
    }

    private func dockLensInline(for item: TickerItem) {
        lensDockedInlineIDs.insert(item.id)
        openReading(for: item)
    }

    // MARK: - Keyboard Triage (Preserving J/K/E/⌘Z when Leitura is key)

    private func handleReadingKeyEquivalent(_ event: NSEvent) -> Bool {
        guard let controller, let panel = scene.panel(for: .reading), panel.isKeyWindow else { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        // ⌘⇧A types nothing, so it works while the reply field has focus.
        if mods == [.command, .shift], key == "a" {
            let open = controller.store.items.first { $0.id == (readingItemID ?? controller.state.selectedItemID) }
            controller.toggleAudioWhisper(for: open)
            return true
        }
        guard !(panel.firstResponder is NSTextView), !(panel.firstResponder is NSTextField) else { return false }
        if mods == .command, key == "z" {
            return controller.undoArchive()
        }
        if mods == [.command, .shift], key == "f" {
            toggleMaximizeReading()
            return true
        }
        if mods == [.command, .shift], key == "t",
           let item = controller.store.items.first(where: { $0.id == controller.state.selectedItemID }) {
            TickerTheaterWindowController.shared.open(item: item, controller: controller)
            return true
        }
        return false
    }

    private func handleReadingKeyDown(_ event: NSEvent) -> Bool {
        guard let controller, let panel = scene.panel(for: .reading), panel.isKeyWindow,
              !(panel.firstResponder is NSTextView), !(panel.firstResponder is NSTextField),
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "j", "\u{f701}":
            controller.moveSelection(by: 1)
            return true
        case "k", "\u{f700}":
            controller.moveSelection(by: -1)
            return true
        case "e", "\u{7f}", "\u{8}", "\u{f728}":
            if let item = controller.store.items.first(where: { $0.id == controller.state.selectedItemID }) {
                if !event.isARepeat { controller.archiveItem(item) }
                return true
            }
            return false
        default:
            return false
        }
    }

    // MARK: - Helpers

    private func saveStripOrigin(_ origin: CGPoint) {
        savedStripOrigin = origin
        defaults.set(NSStringFromPoint(origin), forKey: Self.stripOriginKey)
    }

    private func saveStripWidth(_ width: CGFloat) {
        savedStripWidth = width
        defaults.set(Double(width), forKey: Self.stripWidthKey)
    }

    private func visibleFrame(anchoredTo rect: CGRect?) -> CGRect {
        guard NSApp != nil else { return CGRect(x: 0, y: 0, width: 1440, height: 900) }
        if let rect {
            let center = CGPoint(x: rect.midX, y: rect.midY)
            if let match = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
                return match.visibleFrame
            }
            if let bestOverlap = NSScreen.screens
                .map({ ($0, $0.frame.intersection(rect)) })
                .filter({ !$0.1.isNull && !$0.1.isEmpty })
                .max(by: { ($0.1.width * $0.1.height) < ($1.1.width * $1.1.height) })?.0 {
                return bestOverlap.visibleFrame
            }
        }
        return activeVisibleFrame()
    }

    private func activeVisibleFrame() -> CGRect {
        guard NSApp != nil else { return CGRect(x: 0, y: 0, width: 1440, height: 900) }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        return screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }
}
